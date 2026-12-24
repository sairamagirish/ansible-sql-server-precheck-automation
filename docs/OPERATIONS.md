# Operations runbook

## AWX setup
1. Project: Source Control Type Git, correct URL and branch; use a repo-scoped read-only source-control credential if private. Sync.
2. Template 1: `playbooks/windows_ping.yml`, existing inventory, Windows credential, approved execution environment, Limit one host. Verify `pong`.
3. Template 2: `playbooks/sql-os-precheck.yml`, same settings. Start with one host; no extra vars needed.
4. Confirm report path on target, review HTML, confirm deployed script removed.

## Failure guide
- Project sync 128 / invalid username or token: replace bad Git password with approved fine-grained token with Contents read-only or deploy key; check organization approval and branch.
- `couldn't resolve module/action ansible.windows.win_ping`: install/bundle `ansible.windows` in the execution environment and select that environment.
- `UNREACHABLE`: inspect WinRM/PSRP transport, DNS, TLS trust, credentials, listener and firewall. Do not disable TLS validation as a permanent fix.
- `Access is denied`: verify authorized target account rights and directory ACLs; avoid broad administrator grants.
- `H:` not found: change path to a real local volume. Mapped user drives are not reliably available in remote sessions.
- PowerShell unsigned script: use approved signed scripts and execution policy; do not bypass enforced organizational policy.
- Missing dbatools or GoldenGate: corresponding checks are SKIP, not healthy.
- SQL TLS certificate trust failure: install a trusted certificate. Lab-only override is off by default.
- Report absent: inspect script output, target permissions and path; AWX output is not the HTML file.

## Change control
Run pre-checks ahead of approved maintenance. Review SQL/AG/backup/replication findings and record approvals. This project does not patch, reboot, or remediate servers.
