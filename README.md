# SQL Server OS Pre-Check Automation with Ansible AWX

> Centralized, read-only Windows SQL Server pre-check orchestration using GitHub, Ansible AWX, PowerShell 5.1, and dbatools.

## Purpose
Capture host and database health before planned OS maintenance without performing patching, rebooting, service restarts, or database modifications. AWX connects to each target, deploys the checked-in PowerShell script, runs it locally, generates an HTML report on the target, and removes the deployed script even if execution fails.

## Status and scope
**Starter implementation, not production-certified.** The PowerShell starter covers host memory, CPU, uptime, drive-letter disks, selected pending reboot indicators, named SQL services, named-instance connectivity, database state, basic full-backup age, and optional GoldenGate `INFO ALL` raw output. AG health, SQL Agent job history, and detailed TempDB checks are **not implemented yet**; the report marks them SKIP. The original validated PowerShell v4 can replace the starter file after review. Do not interpret SKIP as PASS.

## Repository layout
- `playbooks/windows_ping.yml`: connection smoke test
- `playbooks/sql-os-precheck.yml`: AWX execution and cleanup
- `scripts/SQL-OS-PreCheck.ps1`: starter read-only collector
- `vars/precheck.yml`: nonsecret paths and options
- `docs/OPERATIONS.md`: deployment and troubleshooting
- `docs/SECURITY.md`: least-privilege and safety rules
- `examples/inventory.example.yml`: nonproduction sample only
- `.github/workflows/lint.yml`: YAML and Ansible syntax linting

## Prerequisites
- AWX inventory and Windows credential already configured; working WinRM/PSRP connection.
- Approved execution environment containing `ansible.windows` collection and its Windows transport dependencies.
- Windows PowerShell 5.1 or later on target; approved script execution policy and rights to collect data.
- `H:` volume on targets, or update `vars/precheck.yml` to a valid path.
- dbatools installed on target for SQL checks; GoldenGate optional.
- SQL login permissions for read-only metadata, database/backup/AG/Agent queries as appropriate.

## Quick start
1. Fork or create the repository and commit its contents; never commit passwords or reports.
2. In AWX create or update a Git project pointing to your repository and the correct branch. Sync successfully.
3. Use existing Windows inventory, machine credential, and approved execution environment.
4. Create a Job Template using `playbooks/windows_ping.yml`; set **Limit** to one approved host. Launch and confirm `pong`.
5. Create a second Job Template using `playbooks/sql-os-precheck.yml`, the same inventory and credential, and the same one-host limit.
6. Review `vars/precheck.yml` for actual drive paths and approved certificate settings. Launch.
7. Inspect job output and the generated HTML under `H:\SQLPreCheck\Reports` on the target.
8. Review FAIL, WARN, and SKIP items before authorizing any maintenance. Expand scope only after validation.

No AWX Extra Variables are required for the default setup. The job template Limit is important because `hosts: all` otherwise targets every inventory host. `serial: 1` processes one host at a time, not one host total.

## Configuration
| Variable | Default | Meaning |
|---|---|---|
| `script_directory` | `H:\SQLPreCheck` | Temporary deployment folder on target |
| `script_name` | `SQL-OS-PreCheck.ps1` | Script copied from Git checkout |
| `report_directory` | `H:\SQLPreCheck\Reports` | HTML report destination on target |
| `ogg_executable` | `F:\OGG\gghome\ggsci.exe` | Optional GGSCI executable |
| `trust_self_signed_certificate` | `false` | Lab-only dbatools certificate override |

## Checks and interpretation
| Check | Behavior |
|---|---|
| CPU/memory | WARN >=85%, FAIL >=95% |
| Drive-letter free space | WARN <20%, FAIL <10% |
| Uptime | WARN >90 days |
| Reboot indicators | WARN if selected registry flags exist |
| Named SQL instances | Discover and connect locally via dbatools |
| Database state | FAIL if not Normal |
| User database full backups | WARN >24h, FAIL >48h or missing; tune to policy |
| GoldenGate | Raw INFO ALL only, no process status grading |
| AG/Agent/TempDB detail | SKIP in starter; integrate tested v4 implementation |

These thresholds are examples, not universal change-approval criteria. The script does not cover all mounted volumes, all reboot indicators, or all SQL configuration cases.

## Expected execution flow
GitHub -> AWX Project Sync -> Job Template -> Windows management connection -> Copy script -> Run locally -> HTML on target -> Delete copied script -> Report summary in AWX.

## Roadmap
- Integrate and regression-test full PowerShell v4 sections: AG replicas, SQL Agent jobs, TempDB files/growth/free space, backup exclusions, and GoldenGate process/lag status.
- Add report collection to secured central storage with retention controls.
- Add Pester tests and sanitized fixture-based tests; pin dependency versions.
- Add explicit nonzero exit on collection failures and configurable maintenance gating.

## License
No license granted by default. Add a license only after confirming organizational ownership and approval.
