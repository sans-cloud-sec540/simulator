# SANS Cloud Security Flight Simulator launch template
variable "vm_version" {
  type        = string
  description = "Set by the AMI sharing instructions; the newest shared AMI is always used"
  default     = "latest"
}

variable "instance_type" {
  type = string
  # default = "m5.xlarge"     # $147/mo
  # default = "m6i.xlarge"    # $140/mo
  default = "m7i-flex.xlarge" # $138/mo
}

variable "availability_zone" {
  type    = string
  default = "us-east-2a"
}

variable "trusted_cidr" {
  type        = string
  description = "Trusted CIDR address allowed to access the VM"
  default     = "600.500.400.300/200"
}

variable "ami_owner" {
  type        = string
  description = "Account that owns the AMI"
}

variable "course_number" {
  type        = string
  description = "SANS course name"
  default     = "sec540"
}

variable "course_version" {
  type        = string
  description = "SANS Course Version ... eg m01-01"
  default     = "m01-01"
  validation {
    condition     = can(regex("^[a-z][0-9][0-9]-[0-9][0-9]$", var.course_version))
    error_message = "Lower-case SANS Course Release ... eg m01-01"
  }
}

terraform {
  required_version = ">= 1.4.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~>3.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~>2.4"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~>4.0"
    }
    publicip = {
      source  = "nxt-engineering/publicip"
      version = "0.0.9"
    }
    htpasswd = {
      source  = "loafoe/htpasswd"
      version = "2.3.0"
    }
  }
}

provider "aws" {
  region = "us-east-2"
  default_tags {
    tags = {
      Course        = upper(var.course_number)
      CourseVersion = var.course_version
    }
  }
}

provider "publicip" {
  provider_url = "https://ipinfo.io/" # optional
  timeout      = "10s"                # optional

  # 1 request per 500ms
  rate_limit_rate  = "500ms" # optional
  rate_limit_burst = "1"     # optional
}

data "aws_ami" "ami" {
  most_recent = true

  filter {
    name   = "name"
    values = ["author-${lower(var.course_number)}-${var.course_version}-flight-simulator-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  owners = [var.ami_owner]
}

data "publicip_address" "default" {
}

locals {
  allowed_cidr = (var.trusted_cidr != "600.500.400.300/200" ? var.trusted_cidr : "${data.publicip_address.default.ip}/32")

  # Services are reached at https://<service>-<a-b-c-d>.sslip.io, which resolves to the Elastic IP.
  sslip_io_domain = "${replace(aws_eip.vm.public_ip, ".", "-")}.sslip.io"

  range_user = "range-${random_string.range_id.result}"

  bootstrap_script = <<EOF
#!/bin/bash
## This line is needed until tf-cloudinit module is updated - https://github.com/sans-sroc/tf-cloudinit/issues/56
(chpasswd <<< "student:StartTheLabs" 2>&1 >/dev/null && echo "Password Configuration Success") || echo "Password Configuration Error"
rm -f /home/student/.ssh/known_hosts || true
EOF

  # The DevOps server reads this file on boot for its range domain and sign-in password.
  range_config = jsonencode({
    sans_range_id                    = random_string.range_id.result,
    sans_range_domain_name           = local.sslip_io_domain,
    sans_range_smart_proxy_password  = random_pet.proxy_pass.id,
    sans_range_traefik_auth_password = base64encode("${local.range_user}:${htpasswd_password.range.bcrypt}"),
  })

  aws_config = (jsonencode({
    access_key_id     = "REPLACE_ME",
    secret_access_key = "REPLACE_ME",
    region            = "REPLACE_ME"
  }))

  azure_config = (jsonencode({
    tenant_id            = "REPLACE_ME",
    client_id            = "REPLACE_ME",
    client_secret        = "REPLACE_ME",
    subscription_id      = "REPLACE_ME",
    location             = "REPLACE_ME",
    virtual_machine_size = "AUTO_CONFIGURED"
  }))
}

resource "random_pet" "ssh_key_name" {
  separator = "-"
}

resource "random_string" "range_id" {
  length  = 8
  lower   = true
  numeric = true
  upper   = false
  special = false
}

resource "random_pet" "range_pass" {
  length    = 4
  separator = "_"
}

resource "htpasswd_password" "range" {
  password = random_pet.range_pass.id
  salt     = random_string.range_id.result
}

# The SOCKS proxy port is closed by the security group; this replaces its default password.
resource "random_pet" "proxy_pass" {
  length    = 4
  separator = "_"
}

resource "aws_vpc" "main" {
  cidr_block = "10.54.0.0/16"

  tags = {
    Name = "${upper(var.course_number)}-Simulator-${random_pet.ssh_key_name.id}"
  }
}

resource "aws_subnet" "subnet1" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.54.1.0/24"
  availability_zone = var.availability_zone

  tags = {
    Name = "Subnet1 ${random_pet.ssh_key_name.id}"
    Type = "Public"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_route_table" "rt1" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "Public ${random_pet.ssh_key_name.id}"
  }
}

resource "aws_route_table_association" "rta1" {
  subnet_id      = aws_subnet.subnet1.id
  route_table_id = aws_route_table.rt1.id
}

resource "aws_security_group" "vm" {
  name        = "sg${upper(var.course_number)}VM"
  description = "${upper(var.course_number)} VM network traffic"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH from admin ip"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [local.allowed_cidr]
  }

  # The range sign-in page protects the services, and cloud workloads in the labs call them.
  ingress {
    description = "HTTP from anywhere - redirects to HTTPS"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS from anywhere"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "sg${upper(var.course_number)}VM-${random_pet.ssh_key_name.id}"
  }
}

resource "aws_instance" "vm" {
  ami                    = data.aws_ami.ami.id
  instance_type          = var.instance_type
  key_name               = random_pet.ssh_key_name.id
  subnet_id              = aws_subnet.subnet1.id
  vpc_security_group_ids = [aws_security_group.vm.id]
  root_block_device {
    volume_size = 200
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  associate_public_ip_address = true

  lifecycle {
    ignore_changes = [ami]
  }

  #userdata
  user_data_replace_on_change = false
  user_data                   = <<EOF
#cloud-config
cloud_final_modules:
- [users-groups,always]
- [write_files,always]
- [scripts_user,always]
users:
  - name: student
    shell: /bin/bash
    lock_passwd: false
    ssh_authorized_keys:
      - ${tls_private_key.ssh.public_key_openssh}
write_files:
  - encoding: b64
    content: ${base64encode(local.bootstrap_script)}
    path: /root/bootstrap_student
    permissions: "0700"
  - encoding: b64
    content: ${base64encode(local.range_config)}
    path: /home/student/config/range-config.json
    permissions: "0600"
    owner: "student:student"
  - encoding: b64
    content: ${base64encode(local.aws_config)}
    path: /home/student/config/aws-config.json
    permissions: "0600"
    owner: "student:student"
  - encoding: b64
    content: ${base64encode(local.azure_config)}
    path: /home/student/config/azure-config.json
    permissions: "0600"
    owner: "student:student"
runcmd:
  - /root/bootstrap_student
  - chmod 0700 /home/student/.ssh
  - chmod 0600 /home/student/.ssh/authorized_keys
  - chmod 0666 /etc/docker/compose/auth/config.yaml
  - "echo 'RangeId: ${random_string.range_id.result}' > /etc/SANS_RANGE_ID"
EOF

  tags = {
    Name = "${upper(var.course_number)}-Simulator-${random_pet.ssh_key_name.id}"
  }
}

# A fixed public IP keeps the sslip.io URLs the same after the server is stopped and started.
# It is allocated before the instance so the domain can be written into range-config.json.
resource "aws_eip" "vm" {
  domain = "vpc"

  tags = {
    Name = "${upper(var.course_number)}-Simulator-${random_pet.ssh_key_name.id}"
  }
}

resource "aws_eip_association" "vm" {
  instance_id   = aws_instance.vm.id
  allocation_id = aws_eip.vm.id
}

resource "tls_private_key" "ssh" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "generated_key" {
  key_name   = random_pet.ssh_key_name.id
  public_key = tls_private_key.ssh.public_key_openssh
}

resource "local_sensitive_file" "private_key" {
  content         = tls_private_key.ssh.private_key_pem
  filename        = "aws-breakglass-ssh-key.pem"
  file_permission = "0600"
}

output "environment_summary" {
  value = <<END_SUMMARY
  Latest AMI:  ${data.aws_ami.ami.id} - ${data.aws_ami.ami.name}
  Running AMI: ${aws_instance.vm.ami}
  Public IP:   ${aws_eip.vm.public_ip}

  Range URL:       https://range-${local.sslip_io_domain}
  Range Username:  ${local.range_user}
  Range Password:  ${random_pet.range_pass.id}

  Range Services
    Lab Instructions:  https://workbook-${local.sslip_io_domain}
    OpenVSCode Server: https://code-${local.sslip_io_domain}/?workspace=/home/student/sec540.code-workspace
    GitLab:            https://gitlab-${local.sslip_io_domain}
    Vault:             https://vault-${local.sslip_io_domain}
    Keycloak:          https://login-${local.sslip_io_domain}/admin/dm/console
    Moonlight:         https://moonlight-${local.sslip_io_domain}
    Defect Dojo:       https://dojo-${local.sslip_io_domain}

  Local IP:        ${data.publicip_address.default.ip}
  SSH Allow CIDR:  ${local.allowed_cidr}

  SSH Connect Command

    ssh -i aws-breakglass-ssh-key.pem student@${aws_eip.vm.public_ip}

  END_SUMMARY
}
