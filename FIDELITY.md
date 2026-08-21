# FIDELITY.md — where the emulator lied to you

Document behaviours LocalStack did **not** reproduce faithfully. Aiven MySQL is **real** managed MySQL over TLS.

## RDS `aws_db_instance` is unlicensed on LocalStack Hobby (501)

- **What LocalStack did:** `tflocal apply` of RDS returned HTTP `501`. `storage_encrypted` was echoed, not enforced.
- **How I detected it:** Group / CI `make up` failed on the data module; switched to Aiven + Secrets Manager envelope (PR #7).
- **What I'd verify on real AWS:** `CreateDBInstance` succeeds; `StorageEncrypted: true`; not publicly accessible.

## ELBv2 (ALB) is not on LocalStack Hobby (501)

- **What LocalStack did:** `aws_lb` / ELBv2 apply returned `InternalFailure` / 501.
- **How I detected it:** Service module apply failed until ALB was removed; `app_url` now uses EC2 `public_ip` (PR #6, authored).
- **What I'd verify on real AWS:** ALB target health vs `/readyz` during deliberate degradation.

## Custom security groups are not enforced

- **What LocalStack did:** Only the `default` SG affects EC2 traffic; custom SG rules are IaC theatre.
- **How I detected it:** SG changes after create did not alter reachability until instance replace.
- **What I'd verify on real AWS:** Reachability tests after SG changes without replace.

## EC2 docker backend often falls back to mock AMI in CI

- **What LocalStack did:** Even with docker.sock mounted, Hobby may stay in mock mode and never register `localstack-ec2/app:ami-*` images.
- **How I detected it:** `describe-images` returned canned AMIs; CI falls back to runner-hosted container + `APP_URL=http://127.0.0.1:3000` (group golden CI).
- **What I'd verify on real AWS:** Real AMI launch + user-data actually starts the process.

## Declared instance sizes are IaC-only

- **What LocalStack did:** `t3.small` does not cap CPU/RAM; the Codespace/runner is the limit.
- **How I detected it:** k6 numbers differ on 2-core vs 4-core with identical Terraform.
- **What I'd verify on real AWS:** CloudWatch metrics match instance class.

## Aiven free tier sleeps when idle

- **What Aiven did:** Service pauses; first connections fail until console wake / retry loop.
- **How I detected it:** `scripts/seed.sh` retries 36×5s; fails until service woken.
- **What I'd verify in prod:** Paid tier or pool with backoff.

## TLS required for Aiven (not docker-compose MySQL)

- **What changed vs A1:** App uses TLS (`rejectUnauthorized: false` / optional CA VERIFY_CA). Plain TCP fails.
- **How I detected it:** Boot / seed errors without SSL; succeeds with REQUIRED or CA file.
- **What I'd verify:** Certificate rotation in Aiven console.

## No ECR — pipeline tags LocalStack EC2 images

- **What we do:** CI builds/scans and tags `localstack-ec2/app:ami-<sha12>`; Terraform `ami` is `ami-<sha12>` (not the full docker tag).
- **How I detected it:** ECR not on Hobby; `InvalidAMIID.Malformed` when passing the full tag.
- **What I'd verify on real AWS:** ECR + immutable digests.
