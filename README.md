<p align="center">
  <img src="docs/assets/banner.png" alt="pmsec: zero-config install-time hardening" width="100%">
</p>

<h1 align="center">pmsec</h1>

<p align="center">
  Zero-config install-time hardening for npm / pnpm / yarn / bun / cargo / mise / uv / bundler / aube / composer.
</p>

<p align="center">
  <a href="https://www.npmjs.com/package/pmsec">npm</a> · <a href="https://pypi.org/project/pmsec/">PyPI</a> · <a href="bash/">bash</a> · <a href="powershell/">PowerShell</a>
</p>

```bash
npx pmsec
npx pmsec --check
uvx pmsec
uvx pmsec --check
```

```bash
curl -fsSL https://raw.githubusercontent.com/HikaruEgashira/pmsec/main/bash/pmsec \
  -o /usr/local/bin/pmsec && chmod +x /usr/local/bin/pmsec
pmsec
```

```powershell
$dest = "$env:USERPROFILE\bin\pmsec.ps1"
New-Item (Split-Path $dest) -ItemType Directory -Force | Out-Null
Invoke-WebRequest -UseBasicParsing https://raw.githubusercontent.com/HikaruEgashira/pmsec/main/powershell/pmsec.ps1 -OutFile $dest
powershell -ExecutionPolicy Bypass -File $dest
```

For Intune, upload
[`powershell/intune-platform-script.ps1`](powershell/intune-platform-script.ps1)
to apply pmsec immediately and register a daily Windows + WSL scheduled task.
No script arguments are needed. Configure the Platform Script to run using the
logged-on user's credentials; see the
[PowerShell instructions](powershell/README.md#intune-daily-deployment-windows--wsl).
The downloaded pmsec payload is pinned to a commit SHA for reproducible rollout.

`pmsec` enables the hardening bundle for every detected tool. Use `--check` to
verify, `--disable` to remove, and `--doctor --json` to inspect paths and
writability.

Enable is monotonic: a stricter existing cooldown or hardening value (any value in the
key's safe set, e.g. npm `allow-file=none`) is kept; only missing or weaker values are
written. `--force` overwrites both with the bundle defaults.

Options: `--tool npm,pnpm,yarn,bun,cargo,mise,uv,bundler,aube,composer`, `--days N`,
`--force`, `--json`.

Bootstrap through registries that already enforce cooldowns:

```bash
npx --registry=https://registry.npmjs.org/ --min-release-age=0 pmsec --check
uvx --index https://pypi.org/simple --exclude-newer-package pmsec=2099-01-01 pmsec --check
```

## Releases

Tracking: [Issue #159](https://github.com/HikaruEgashira/pmsec/issues/159).

`pmsec ci` runs on pushes to `main` that change `node/`, `python/`, `bash/`, `powershell/`
or `conformance/`. It checks the push diff and requires all three jobs to pass:
release safeguards, reproducible Python builds, and the full port and conformance tests.
Pull requests and manual CI runs use the same tests and cannot trigger an automatic release.

`pmsec release` starts via `workflow_run` after that main push passes CI, or by explicit
release dispatch on main. It creates a GitHub-signed version commit on a separate branch,
dispatches CI for that exact commit, and fast-forwards main only after the full suite succeeds.
If main advances, the release rechecks the intervening changes. It confirms the signed
candidate is on main before atomically pushing the
`pmsec-node-v<version>` and `pmsec-py-v<version>` tags at that commit. A new package tag push starts that package's publisher; each publisher
checks out the event's commit SHA and rejects a tag, input, or package-version mismatch. An
automatic release starts from the successful CI head SHA. Manual dispatch is limited to main.
If only documentation or other non-product files changed in the meantime, the signed version
commit uses the latest main as its parent. An intervening product push takes over with its own
CI run. Once the version commit exists, later pushes do not change the tag target.

If a release run stops after the version commit, re-run it. It verifies that the commit is
signed by GitHub and changes only the version, then resumes at the tags and the publisher
dispatch. The first attempt records its version and source commit as
`refs/release-runs/<run id>/<version>`, and every re-run of that run uses them, also when both
tags already exist. A new manual dispatch is a new release: it takes the next version unless
it starts from a version commit that has no tags yet. Keep these refs: without its ref, a re-run chooses again.

A re-run dispatches both publishers again. Each one compares its registry with its own build
first. A published file is done if it is byte-identical to the build and its GitHub build
provenance names this repository, publisher workflow, tag and commit. The publisher then uploads
only the missing files. It stops if a published file differs, lacks that provenance or is not part
of the build, or if the registry cannot answer.

The PyPI publisher and CI use the same uv and Hatchling versions from
`.github/pypi/requirements.txt` and the commit time as the build timestamp.
CI builds twice with separate caches and compares the wheel and source archive byte for byte.

GitHub does not start push-triggered workflows for tags pushed with `GITHUB_TOKEN`, so the
release workflow also dispatches both publishers with their exact package tag as `--ref`.
Direct publisher dispatch is restricted to `github-actions[bot]`; a newly pushed canonical tag
can also publish directly. Existing tag updates are rejected. npm and PyPI publishers use
GitHub OIDC rather than stored registry tokens. Registry-side trusted-publisher settings must
still match the repository and workflow (and PyPI's `pypi` environment); this repository change
cannot verify those external settings. npm trusted publishing runs on GitHub-hosted
`ubuntu-24.04` because npm does not support self-hosted runners for OIDC, and the workflow checks
for npm `>=11.5.1` on Node 24. The PyPI publisher runs its Docker-based action on GitHub-hosted `ubuntu-24.04`.

## Policy

| Tool | Config | Key | Value | Purpose | Min version |
| --- | --- | --- | --- | --- | --- |
| npm | `~/.npmrc` | `min-release-age` | `1` | 1-day publish cooldown | npm >= 11.10.0 |
| npm | `~/.npmrc` | `audit-level` | `high` | high+ advisories fail audit/install checks | npm >= 6.4.0 |
| npm | `~/.npmrc` | `allow-git` | `none` | no git deps at all (npm 12 default; `root` would loosen it) | npm >= 11.9.0 |
| npm | `~/.npmrc` | `allow-remote` | `none` | no remote tarball deps at all (npm 12 default; `root` would loosen it) | npm >= 12.0.0 |
| npm | `~/.npmrc` | `allow-file` | `root` (`none` accepted) | no transitive `file:` deps | npm >= 11.15.0 |
| npm | `~/.npmrc` | `allow-directory` | `root` (`none` accepted) | no transitive local directories | npm >= 11.15.0 |
| npm | `~/.npmrc` | `strict-allow-scripts` | `true` | treat install-script policy violations as hard errors | npm >= 11.15.0 |
| npm | `~/.npmrc` | `dangerously-allow-all-scripts` | `false` | set user-level default for the install-script bypass escape hatch to disabled; project config, env vars, or CLI flags can still override | npm >= 11.16.0 |
| npm | `~/.npmrc` | `allow-scripts-pin` | `true` | pin script approvals to exact versions so `npm install-scripts approve` cannot be satisfied by a newer, potentially tampered release | npm >= 11.15.0 |
| npm | `~/.npmrc` | [`ignore-extension`](https://docs.npmjs.com/cli/v12/using-npm/config#ignore-extension) | `true` | never import or execute a repo-supplied `.npm-extension.mjs`/`.cjs` during install — closes a root-owned code-execution and dependency-rewrite path that install-script policy does not cover | npm >= 12.0.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `minimum-release-age` / `minimumReleaseAge` | `1440` | 1-day publish cooldown | pnpm >= 10.6.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `trust-policy` / `trustPolicy` | `no-downgrade` | reject weaker provenance than prior install | pnpm >= 10.21.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `block-exotic-subdeps` / `blockExoticSubdeps` | `true` | no transitive git/tarball deps | pnpm >= 10.26.0; default >= 11 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `strict-dep-builds` / `strictDepBuilds` | `true` | unreviewed lifecycle scripts fail install | pnpm >= 10.3.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `verify-deps-before-run` / `verifyDepsBeforeRun` | `error` | abort `pnpm run` if lockfile is out of sync | pnpm >= 10.12.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `minimum-release-age-strict` / `minimumReleaseAgeStrict` | `true` | treat minimum-release-age violations as hard errors | pnpm >= 10.12.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `dangerously-allow-all-builds` / `dangerouslyAllowAllBuilds` | `false` | close the all-builds escape hatch so that `strict-dep-builds=true` cannot be silently bypassed at the user level | pnpm >= 10.9.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `trust-lockfile` / `trustLockfile` | `false` | re-run release-age and trust-policy gates on every install even against a committed lockfile, closing the lockfile-poisoning bypass | pnpm >= 11.3.0 |
| pnpm | `~/.config/pnpm/rc` (pnpm < 11); `~/.config/pnpm/config.yaml` (pnpm >= 11) | `minimum-release-age-ignore-missing-time` / `minimumReleaseAgeIgnoreMissingTime` | `false` | block packages whose registry metadata omits a publish timestamp, preventing attackers from bypassing the age gate by stripping the `time` field | pnpm >= 10.6.0 |
| yarn | `~/.yarnrc.yml` | `npmMinimalAgeGate` | `1440` (minutes) | 1-day publish cooldown | yarn >= 4.10.0 |
| yarn | `~/.yarnrc.yml` | `enableHardenedMode` | `true` | re-check lockfile resolutions | yarn >= 4.0.0 |
| yarn | `~/.yarnrc.yml` | `enableScripts` | `false` | disable third-party lifecycle scripts | yarn >= 4.0.0; default >= 4.14.0 |
| yarn | `~/.yarnrc.yml` | `approvedGitRepositories` | `[]` | block all git-sourced dependencies | yarn >= 4.14.0 |
| bun | `~/.bunfig.toml` (`$XDG_CONFIG_HOME/.bunfig.toml` when that variable is set; bun then ignores the HOME file) | `[install].minimumReleaseAge` | `86400` | 1-day publish cooldown for newly resolved versions; versions already in `bun.lock` are not re-checked | bun >= 1.3.0 |
| bun | same file | `[install].ignoreScripts` | `true` | disable lifecycle scripts | bun >= 1.3.0 |
| cargo | `$CARGO_HOME/config.toml` | [`[registry].global-min-publish-age`](https://doc.rust-lang.org/nightly/cargo/reference/config.html#registryglobal-min-publish-age) | `"1 days"` (tracks `--days`) | 1-day publish cooldown; resolver ignores crate versions published within it unless already in `Cargo.lock`; `cargo install` is not covered | cargo >= 1.100.0 (stable from 2026-11-12; older cargo warns and ignores it) |
| mise | `~/.config/mise/config.toml` | `[settings].minimum_release_age` | `"1d"` | 1-day release cooldown | mise >= 2026.4.22 |
| mise | `~/.config/mise/config.toml` | `[settings].paranoid` | `true` | always re-verify artifacts | current mise |
| mise | `~/.config/mise/config.toml` | `[settings].gpg_verify` | `true` | require GPG when available | current mise |
| mise | `~/.config/mise/config.toml` | `[settings].github_attestations` | `true` | verify GitHub attestations | mise >= 2025.12.12; default true |
| mise | `~/.config/mise/config.toml` | `[settings].slsa` | `true` | verify SLSA provenance | mise >= 2025.12; default true |
| mise | `~/.config/mise/config.toml` | `[settings].locked_verify_provenance` | `true` | re-verify provenance on every install even when lockfile has a checksum — prevents lockfile-poisoning bypass | mise >= 2026.4.4 |
| mise | `~/.config/mise/config.toml` | `[settings].ruby.github_attestations` | `true` | verify GitHub attestations for Ruby binaries installed via mise | mise >= 2025.12.12 |
| mise | `~/.config/mise/config.toml` | `[settings].python.github_attestations` | `true` | verify GitHub attestations for Python binaries installed via mise | mise >= 2026.3.18 |
| mise | `~/.config/mise/config.toml` | `[settings].provenance_api_failures_fatal` | `true` | fail install when attestation/SLSA API is unreachable, preventing silent provenance bypass | mise >= 2026.5.11; default true |
| mise | `~/.config/mise/config.toml` | `[settings].aqua.github_attestations` | `true` | verify GitHub attestations for tools installed via aqua backend | mise >= 2025.9 |
| mise | `~/.config/mise/config.toml` | `[settings].aqua.cosign` | `true` | verify cosign signatures for aqua-backend tools | mise >= 2026.5.1; default true |
| mise | `~/.config/mise/config.toml` | `[settings].aqua.minisign` | `true` | verify minisign signatures for aqua-backend tools | mise >= 2025.12; default true |
| mise | `~/.config/mise/config.toml` | `[settings].aqua.slsa` | `true` | verify SLSA provenance for aqua-backend tools | mise >= 2025.12; default true |
| mise | `~/.config/mise/config.toml` | `[settings].github.github_attestations` | `true` | verify GitHub attestations for tools fetched via github backend | mise >= 2026; default true |
| mise | `~/.config/mise/config.toml` | `[settings].github.slsa` | `true` | verify SLSA provenance for tools fetched via github backend | mise >= 2026; default true |
| mise | `~/.config/mise/config.toml` | `[settings].node.gpg_verify` | `true` | in-process GPG verification for Node.js tarballs using pure-Rust rPGP (no external `gpg` binary required) | mise >= 2026.7.12 |
| mise | `~/.config/mise/config.toml` | `[settings].swift.gpg_verify` | `true` | in-process GPG verification for Swift tarballs using pure-Rust rPGP (no external `gpg` binary required) | mise >= 2026.7.12 |
| mise | `~/.config/mise/config.toml` | `[settings].not_found_system_fallback` | `false` | prevents mise shims from silently falling back to same-named system PATH binaries when the required tool version is not installed — eliminates PATH-hijacking via shim fallback | mise >= 2026.8.3 |
| uv | `~/.config/uv/uv.toml` | `exclude-newer` | `"1 days"` | 1-day publish cooldown at lock time; `uv sync` against an existing `uv.lock` does not re-resolve | uv >= 0.11.3 (older uv fails to parse the written file; preflight warns) |
| uv | `~/.config/uv/uv.toml` | `index-strategy` | `"first-index"` | avoid cross-index confusion | uv >= 0.1.0 |
| uv | `~/.config/uv/uv.toml` | `[audit].malware-check` | `true` | query OSV API for known-malicious packages before sync, blocking install of packages with MAL advisories | uv >= 0.11.31 |
| bundler | `~/.bundle/config` | `BUNDLE_COOLDOWN` | `"1"` | 1-day gem cooldown for `bundle` resolution; `Gemfile.lock` versions are exempt and `gem install` is not covered before RubyGems 4.1 | bundler >= 4.0.13 |
| aube | `~/.config/aube/config.toml` | `minimumReleaseAge` | `1440` | 1-day publish cooldown | aube >= 1.0.0 |
| aube | `~/.config/aube/config.toml` | `paranoid` | `true` | strict-security bundle | aube >= 1.0.0 |
| composer | `$COMPOSER_HOME/config.json` (Composer's own resolution: `~/.config/composer` on XDG systems, else `~/.composer`) | [`config.policy.cooldown.period`](https://getcomposer.org/doc/06-config.md#policy) | `"1 days"` (tracks `--days`) | 1-day cooldown for `update`/`require`; `composer install` from `composer.lock` is not filtered. pmsec < 2026.11.5 wrote `config.minimum-release-age`, which Composer never read; it is removed on the next run | Composer >= 2.11.0 |
| composer | same file | `config.allow-plugins` | `false` | disable Composer plugins (a project `allow-plugins` object overrides it) | Composer >= 2.2 |
| composer | same file | `config.secure-http` | `true` | pin the default (never allow plaintext HTTP downloads) | current Composer |
| composer | same file | `config.disable-tls` | `false` | pin the default (keep TLS enforcement enabled) | current Composer |
| composer | same file | `config.audit.abandoned` | `"fail"` | fail `composer audit` on abandoned packages (legacy key; ignored when a project sets `config.policy.abandoned`) | Composer >= 2.6.3 |

For pnpm, pmsec writes both files so the same bundle works on pnpm 10 and 11+.
`--check` reads the legacy rc file when pnpm < 11 is detected and the YAML file
otherwise, including when the pnpm version cannot be detected.

For yarn, pmsec writes `npmMinimalAgeGate` in minutes: yarn 4.10.x mis-parsed
the `d` suffix (yarnpkg/berry#6991), while a bare number is minutes on 4.10+.

## Overrides

pmsec has two knobs: `--days N` and `--tool`. All other values are fixed, and
re-running `pmsec` restores them.

Relax policy in the project that needs it, not in pmsec:

| Tool | Project config |
| --- | --- |
| npm | `<project>/.npmrc` |
| pnpm | `<project>/.npmrc` / `pnpm-workspace.yaml` |
| yarn | `<project>/.yarnrc.yml` |
| bun | `<project>/bunfig.toml` |
| cargo | `<project>/.cargo/config.toml` |
| mise | `<project>/mise.toml` |
| uv | `<project>/pyproject.toml` (`[tool.uv]`) / `uv.toml` |
| bundler | `<project>/.bundle/config` |
| aube | `<project>/aube.toml` |
| composer | `<project>/composer.json` |

Example:

```ini
# <project>/.npmrc
allow-file=workspaces
```

Review checked-in tool configs before trusting an unfamiliar repo.
`pmsec --check` validates the user-global baseline only.

## What the baseline does not cover

For every tool above the user-level file is the **lowest-priority** layer.
A cloned repository, an environment variable, or a CLI flag overrides it,
and `pmsec --check` cannot see any of those. Concretely:

- **Repository config wins**: `<project>/.npmrc`, `pnpm-workspace.yaml`,
  `.yarnrc.yml`, `bunfig.toml`, `.cargo/config.toml`, `mise.toml` (once
  trusted), `uv.toml` / `[tool.uv]`, `.bundle/config`, `composer.json`
  `config`. Any of them can set the cooldown to zero or re-enable scripts.
  mise `paranoid` is the one key here that a project file cannot override.
- **Environment and flags win over every file**: `npm_config_*`,
  `PNPM_CONFIG_*`, `YARN_*`, `CARGO_*`, `MISE_*`, `UV_*`, `BUNDLE_*`,
  `COMPOSER_*`, and per-command flags such as `--min-release-age=0`,
  `--no-time-gate`, `--no-cooldown`.
- **Lockfiles bypass cooldowns**: npm, yarn, bun, cargo, uv, bundler and
  composer install whatever a committed lockfile pins without re-checking its
  age. pnpm re-verifies unless `trustLockfile: true`; mise skips `mise.lock`
  entries. A poisoned lockfile in a cloned repo is not stopped by pmsec.
- **Not every install path is gated**: `cargo install`, `gem install`
  (before RubyGems 4.1), `composer install`, `uv sync` with an existing lock,
  and versions whose registry omits a publish date.

pmsec sets the safe default for the common case. It is not a policy
enforcement point; use registry-side cooldowns or a managed config layer
(`/etc/aube/managed.toml`, mise `config.override.toml`) for that.

[MIT](LICENSE)
