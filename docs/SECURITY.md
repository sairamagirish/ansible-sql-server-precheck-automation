# Security and operating rules

## Do
- Keep credentials in AWX Credential objects or an approved secret manager.
- Give GitHub SCM integration repository-specific Contents: Read-only; Metadata: Read-only is automatic for fine-grained tokens.
- Prefer a repository-specific read-only deploy key for long-lived automation where approved.
- Restrict AWX inventories, job template access, and target directory ACLs.
- Pin and review Git commits before production execution; sign approved scripts.
- Use TLS certificate validation and organization-approved WinRM/PSRP authentication.
- Treat HTML reports as sensitive operational information; apply retention and access policies.
- Validate changes in a lab and pilot one host before wider deployment.

## Don't
- Commit PATs, passwords, inventory secrets, private keys, server lists, or production reports.
- Store credentials in Git remote URLs, playbook variables, or job logs.
- Use `ExecutionPolicy Bypass` or certificate validation bypass as a production default.
- Assume missing modules or uncollected checks mean PASS.
- Enable unlimited parallel runs or target the entire inventory without a deliberate Limit.
- Automatically restart SQL services, change GoldenGate configuration, or approve patching based only on this report.

## Limitations
Ansible's `always` block runs after ordinary task failures but cannot guarantee cleanup if the host becomes unreachable or the AWX job is forcibly terminated. Run a separate stale-file audit after interruptions. The report directory persists by design.
