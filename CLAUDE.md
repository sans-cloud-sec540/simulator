# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

Public setup instructions for the SANS Cloud Security Flight Simulator (SEC540 and SEC545), published
at https://sans-cloud-sec540.github.io/simulator/. Students download a Terraform launch template from
the site and apply it in their own AWS account to start a DevOps server from a private, SANS-shared
AMI. There is no application code: the deliverables are the MkDocs pages in `docs/docs/` and the
`.tf` templates in `docs/docs/assets/`.

## Commands

```bash
cd docs && mkdocs serve           # local preview at http://127.0.0.1:8000
cd docs && mkdocs build --strict  # catch broken links and nav errors

terraform fmt -check -recursive docs/docs/assets
# validate a template from a scratch copy so no .terraform/ lands in the repo
mkdir -p "$TMPDIR/tf" && cp docs/docs/assets/sec540/m01/sec540-m01.tf "$TMPDIR/tf/" && cd "$TMPDIR/tf" \
  && terraform init -backend=false && terraform validate
```

Markdown lint rules are in `.markdownlint.yaml` (line length, list indent, and code block style are
off). Pushing to `main` runs `.github/workflows/mkdocs.yml`, which runs `mkdocs gh-deploy` and
publishes the site, so merging to `main` is a release.

## Layout and conventions

- One page per course version, named `<course>-<version>.md` (`sec540-m01.md`, `sec545-l02.md`) so
  the URL is `/simulator/<course>-<version>/`. Older SEC540 pages (`l01.md`, `k01.md`, `j01.md`)
  predate that naming. Each page has a matching template at
  `docs/docs/assets/<course>/<version>/<course>-<version>.tf` (SEC545 templates sit directly in
  `assets/sec545/`) and links to it with a relative Markdown link.
- `docs/hooks.py` appends `?v=<git sha>` to every Markdown link ending in `.tf` so browsers don't
  serve a cached template. Keep template links as plain `[name](./assets/....tf)` links so the hook
  matches them.
- `mkdocs.yml` `nav` lists only the current versions. Older pages stay in the repo and are reached
  from the "Prior Versions" block in `index.md`. Adding a version means: new template folder, new
  page, `nav` entry, and moving the old version into "Prior Versions" in `index.md`.
- External links use `{:target="_blank"}`. Callouts use MkDocs Material admonitions
  (`!!! warning`, `!!! tip`, `??? info`). Nested list content is indented four spaces.

## How a launch template works (SEC540 M01)

Reading `sec540-m01.tf` end to end is the fastest way to understand the range; the parts that span
the template and the docs:

- `data "aws_ami"` picks the newest AMI shared by `var.ami_owner` for the course and version. The
  instructor supplies `ami_owner` and related variables; the docs never hardcode them.
- An Elastic IP gives a fixed public IP. Every service URL is
  `https://<service>.<a-b-c-d>.sslip.io` (`local.sslip_io_domain`), the IP with dots turned to dashes.
- `user_data` is cloud-config that writes `~/config/range-config.json` (range id, domain, Traefik
  basic-auth bcrypt hash, proxy password), placeholder `aws-config.json` / `azure-config.json` files
  that the Lab 1.0 commands fill in later, and runs a bootstrap script.
- `local.sslip_dotted_script` is a bash script embedded in a heredoc and installed as
  `/usr/local/sbin/enable-sslip-dotted-routes.sh`. It issues a `*.<a-b-c-d>.sslip.io` certificate
  and, on older AMIs that only route dashed sslip.io hosts, copies the Traefik routers into
  `/etc/traefik/dynamic/sslip-dotted.yaml`. Inside that heredoc, bash `${...}` must be written as
  `$${...}` or Terraform interpolates it.
- The `environment_summary` output is what students see. `sec540-m01.md` shows a sample of it; when
  you change the output block, update the sample and the prose that explains each field.
- The security group allows SSH only from the caller's public IP (`publicip` provider), so the docs
  tell students to rerun `terraform apply` when their IP changes. HTTPS is open to all and protected
  by the range sign-in page.
