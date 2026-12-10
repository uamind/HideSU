[English](README.md) · [简体中文](README.zh-CN.md)

# HideSU · One-Click Hidden Stack

![License](https://img.shields.io/badge/License-GPL--3.0-3da639.svg)
![Platform](https://img.shields.io/badge/Platform-Android%2012%2B-3ddc84.svg)
![Root](https://img.shields.io/badge/Root-KernelSU%20%7C%20Magisk-ff6900.svg)
![Version](https://img.shields.io/badge/Version-v3.0.2-blue.svg)
![build](https://github.com/uamind/HideSU/actions/workflows/build.yml/badge.svg)
![Stars](https://img.shields.io/github/stars/uamind/HideSU?style=flat&logo=github)

Takes over the entire root-hiding stack in one shot: **SUSFS path masking + mount isolation + property scrubbing + app visibility + integrity spoofing** — with automatic dependency delivery and a 62-item self-check modelled on the *Chunqiu* device-integrity detector (8 inherent items are reported separately and excluded from the score), plus a three-theme WebUI console.

A **KernelSU / Magisk module** for Android 12+, driven entirely from the shell and the module's WebUI — no extra app to install.

> **Current: v3.0.2** — temporary-root support and soft-reboot only. Package: `dist/HideSU-3.0.2.zip`, built by CI on tag. See [temp root & soft-reboot policy](docs/21-临时root与软重启策略.md).
>
> Measured on real devices: Redmi 2510DRK44C (Android 16 / KSU 3.4.2 + SUSFS v2.4.0) — Chunqiu 4.6.4 findings **4 → 2**; Galaxy S23 Ultra (Android 17 / KSU 3.3.1, **temporary root**) — full S0→S5 run, see [v3.0.2 regression report](docs/19-回归报告-v302.md).

![Themes](preview/00-themes.png)
![Core flow](preview/00-flow.png)

> Documentation is written in Chinese; this English README mirrors it section by section.

---

## Install

1. **Download** `HideSU-<version>.zip` from [Releases](https://github.com/uamind/HideSU/releases/latest) (a `SHA256SUMS.txt` is provided — verify it first).
2. **Flash**: KernelSU / Magisk manager → Modules → Install from storage → pick the zip → reboot.
3. **Take over**:

```sh
su -c hidesu apply
su -c hidesu check          # score + failing items
```

WebUI: manager → Modules → HideSU → Open (no extra app needed).
Three themes, switchable at any time (top-right A/B/C): **A Neon Night (default)** / B Minimal Mist / C Terminal Matrix. The choice is remembered.

## Build from source

```bash
./build.sh                       # → dist/HideSU-3.0.2.zip
```

The script does exactly three things: strip `.DS_Store`, normalise permissions (dirs 755 / scripts 755 / assets 644), and `zip -rX`. No network access — dependencies are delivered on-device by `depfetch` from `deps/catalog.tsv`.

## CI (GitHub Actions)

`.github/workflows/build.yml` runs two gates on every push / PR and **publishes a Release on tag**:

| Stage | What it does |
|---|---|
| lint | collects every script with an sh shebang under `build.sh` / `module/` / `tools/` → `bash -n` each; then runs `tools/verify_ash_compat.sh` under busybox ash (no brace expansion in the ksud chain, mkdir semantics, zero `adb_enabled` references) |
| build | `./build.sh` → verify the package structure (all required entries present, no `.DS_Store`/`.bak`, scripts and `update-binary` executable) → `sha256sum` → upload artifact |
| release | `v*` tags only: assert the tag matches `module.prop`, then create the Release from `docs/RELEASE-<tag>.md` with the zip and `SHA256SUMS.txt` attached |

So a release is: bump `module/module.prop`, write `docs/RELEASE-v<version>.md`, then `git tag -a v<version> && git push origin v<version>`.

> The zip is not byte-reproducible across machines (zip stores mtimes), so the authoritative checksum is the attached `SHA256SUMS.txt`, not the one in the release notes.

## What it does

| Layer | Content | Depends on |
|---|---|---|
| L1 kernel masking | SUSFS `add_sus_path` / `set_umount` hides `/data/adb` and the module directory | kernel with SUSFS |
| L2 mount isolation | Zygisk-Next (Zygisk runtime); Zygisk-Assistant is installed but **disabled by default** — its forced unmount added a new "mount gap" finding on Chunqiu 4.6.4 | auto-installed |
| L3 property scrubbing | 10 `ro.*` rewrites (debuggable / secure / tags / verifiedboot / vbmeta…) | resetprop |
| L4 app visibility | TrickyStore `target.txt` + HMA templates | auto-installed + manual grant |
| L5 integrity | TrickyStore keybox + PlayIntegrityFork fingerprint | you supply the keybox |

On top of that sits a **syscall filter**: the `fgetpriority` kernel module (reusing an official module already on the device when present, falling back to 8 bundled KMI variants) filters `getpriority` / `setpriority` / `ioprio_*` side channels.
> Honest note: a v3.0.1 rmmod A/B test proved the module loads and patches correctly, but "hidden app list detected" **is not caused by it** (HMA presence detection uses other channels) — that finding is still reported as a known item.

## Dependency delivery

`depfetch ensure` walks `deps/catalog.tsv`, **pinned sha256 + multi-mirror fallback**:

| Module | Version | Purpose |
|---|---|---|
| Zygisk Next | 1.5.3 | Zygisk runtime |
| Zygisk Assistant | v2.1.4 | denylist forced unmount (disabled by default) |
| Tricky Store | v1.4.1 | KeyStore attestation interception |
| TEESimulator | canary-76 | TEE attestation emulation |
| Play Integrity Fork | v19 | DroidGuard / fingerprint fixes |
| HMA-OSS | oss-177 | app-list isolation (module + manager APK) |

Every entry carries a pinned sha256 and a kernel-variant map; downloads are verified before install, and a dead mirror falls through to the next. Optional components (LSPosed, Zygisk-Assistant…) are only attempted with `OPTIONAL_DEPS=1`.

## Commands

```sh
hidesu apply | revert | status --json | check --json
hidesu deps list | ensure | install <id>
hidesu config export <file> | import <file>   # full config migration (no keybox)
hidesu target add|del|list <pkg>
hidesu selharden cap | apply | verify | status | revert | paths
hidesu mode [status|temp|persist|auto]   # reboot policy + temp root (default soft-only)
hidesu softreboot                        # ksud soft-reboot only, never a full reboot
hidesu bootfix
hidesu log
```

> `selharden` only does what userspace can do: honest capability probing (three-way: feature table + `/proc/config.gz` + dmesg evidence), batch sus_path delivery, bootconfig alignment, all revertible.
> It makes **no promises** about kernel avtab rule-level checks such as `/sys/fs/selinux/context` or `/access`; `verify` always lists the unresolved ones under `residual`.
> Baseline methodology: after any SUSFS behaviour change you must cold-reboot before taking a baseline, otherwise experiment residue turns 3 findings into 7.

## Self-check

62 layered checks, machine-readable output (`hidesu check --json`). The score is **"health of improvable items"**:

- **Inherent items** (`R01 R03 R04 R06 R07 M01 P03 S06`) are still probed and displayed but **excluded from the score** — `uname -r` containing `-ksu`/`-susfs` or hardware-backed KeyStore attestation are facts of a rooted runtime that no shell can change; scoring them would only add noise.
- Everything else is weighted, and each item reports `pass / warn / bad / skip` plus its `layer` and `detail`.

Measured: Redmi (Android 16, persistent root) **96/100**; SM-S9180 (Android 17, temp root + soft-only) **86/100**. The self-check reports facts — it never fakes a pass.

## Repository layout

```
module/            module source (what gets packaged)
  bin/             lib.sh · hidesu · depfetch · selfcheck.sh · hmafeed · tsfeed · piffeed · teesimfeed
  config/          default.conf · targets.d/ · keybox_whitelist
  deps/catalog.tsv dependency manifest (pinned + sha256)
  ko/              fgetpriority kernel module (8 KMI variants)
  webroot/         WebUI (three themes)
docs/              design docs, acceptance, device reports (Chinese, md + docx)
docs/plans/        per-version plans and raw forensics
docs/assets/       on-device screenshot evidence
preview/           UI previews
tools/             hsu_probe (Zygisk probe) · pkgfilter · regression · md2docx
build.sh           packaging script
```

## Design trade-offs (several are counter-intuitive)

- **Zygisk-Assistant is installed but disabled**: its denylist forced unmount makes Chunqiu 4.6.4's mount probe get `EACCES`, which *adds* a "mount gap" finding. Less is more.
- **soft-only, always**: the module only ever issues `ksud soft-reboot`; it never degrades to a full reboot, so it also completes S0→S5 under a temporary root that dies on full reboot.
- **deliver dependencies, never bundle them**: upstream modules move fast, bundled copies rot; delivery + pinned sha256 both tracks upstream and stays reproducible.
- **no keybox in the repo**: a real keybox is device-side truth; it is only written to `/data/adb/hidesu/config/` by the local `adopt` step. The repo keeps a sha256 whitelist placeholder only.
- **busybox ash is the lowest common denominator**: the ksud installer runs `customize.sh` with BusyBox ash (no brace expansion), so the whole tree is written ash-compatible and `tools/verify_ash_compat.sh` guards that property in CI.

## Limitations

- **Kernel string** (`uname -r` containing -ksu/-susfs) cannot be changed from the shell; it needs SUSFS or a rebuilt kernel — self-check P02 flags it.
- **Hardware-backed KeyStore attestation** requires a keybox; none is bundled.
- **HMA scope** is injected automatically by `hmafeed` (676 packages on v3.0.2) — no manual selection needed.
- **Zygisk-Assistant** ships disabled (see above).
- If a target app probes in kernel space (ioctl / eBPF), SUSFS is mandatory; this module only puts the configuration in place.
- Verified only on the device/kernel combinations listed above; on anything else, run `hidesu check` before `apply`.

> "Zero findings" = SUSFS kernel + these five layers + a valid keybox. When something is missing the self-check says so instead of pretending otherwise.

## Third-party components

Modules in the dependency manifest are maintained by their own authors; this repo only verifies and delivers them.

- [Zygisk Next](https://github.com/Dr-TSNG/ZygiskNext) · [Tricky Store](https://github.com/5ec1cff/TrickyStore) · [TEESimulator](https://github.com/JingMatrix/TEESimulator)
- [PlayIntegrityFork](https://github.com/osm0sis/PlayIntegrityFork) · [HMA-OSS](https://github.com/frknkrc44/HMA-OSS) · [Zygisk Assistant](https://github.com/snake-4/Zygisk-Assistant)
- [fgetpriority](https://github.com/aerath-stuff/fgetpriority) (the `.ko` files under `module/ko/`)
- KernelSU / Magisk module template and installer

## Star history

<a href="https://github.com/uamind/HideSU/stargazers">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/uamind/HideSU/master/assets/star-history-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/uamind/HideSU/master/assets/star-history-light.svg" />
    <img alt="Star history" src="https://raw.githubusercontent.com/uamind/HideSU/master/assets/star-history-light.svg" width="760" />
  </picture>
</a>

Drawn from this repository's stargazers by [`tools/star-history/gen_svg.py`](tools/star-history/gen_svg.py) and refreshed daily by GitHub Actions — no third-party chart service that can rate-limit into a broken image.

## Disclaimer

- For **privacy protection and security research on your own devices only** (stopping apps from over-collecting device fingerprints).
- **Prohibited**: fraud, bypassing financial risk controls or anti-fraud systems, evading regulation, or any illegal use.
- Flashing and rooting carry risks (bricking, data loss, voided warranty). Back up first and proceed at your own risk.
- Some apps (banking, payment, government services) forbid rooted devices; circumventing that may violate their terms of service.
- The authors accept no liability for any direct or indirect damage caused by using this module.

## License

[GPL-3.0](LICENSE), matching the KernelSU / Magisk ecosystem; the kernel modules under `module/ko/` come from GPL upstream.
