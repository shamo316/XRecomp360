# PS5 toolchain check on a Mac

**To make packages, use Set Up on the PS5 Builder page instead** ([docs/ps5-setup.md](../../docs/ps5-setup.md)). This page is the older way by hand, for development.

Runs an x86-64 Ubuntu in a small virtual machine and checks the PS5 compiler and C++ library there. This check links and signs nothing for a console. The app's PS5 Builder page uses the same folder to build. Results: `docs/phase-4-results.md`.

Everything lives in one folder, `ThirdParty/ps5-check`. Put these there first, and compare each with its published checksum:

| Path | Content |
|---|---|
| `lima/` | Lima 2.3.1 for macOS arm64, unpacked |
| `downloads/ubuntu-24.04-server-cloudimg-arm64.img` | Ubuntu cloud image |
| `shared/base.tar.gz` | Ubuntu base 24.04.5 for amd64 |
| `shared/llvm-20.1.8.tar.xz` | LLVM source |
| `shared/payload-src/` | PS5 payload SDK at `dfcd88c5` |
| `shared/rexglue-sdk/` | ReXGlue source with submodules, without `out` |
| `shared/static-prototype/` | `tools/static-prototype`, with the code generated as its README says |

Then copy the scripts to `shared/`, and `vm.sh`, `start.sh` and `ps5check.yaml` next to `lima/`. Replace `@FOLDER@` in the yaml file with the full path of the folder. The virtual machine sees `shared/` and nothing else of the Mac.

```bash
LIMA_HOME=$PWD/home lima/bin/limactl start --tty=false --name=ps5check ps5check.yaml
```

| Command | Use |
|---|---|
| `./vm.sh bash /shared/setup.sh` | Unpacks the x86-64 system, once |
| `./start.sh`, `./start.sh stop` | Starts and stops the system after that |
| `./vm.sh x64 bash /shared/packages.sh` | Installs Clang 20 and the build packages |
| `./vm.sh x64 bash /shared/proto.sh`, then `runproto.sh` | Builds and runs the prototype |
| `./vm.sh x64 bash /shared/libcxx20.sh` | Builds the C++ library. First install the toolkit: `make DESTDIR=/root/ps5sdk install` in a copy at `/root/payload` |

`tools/static-prototype/tools/ps5_syntax_check.py` explains the variables for running the source check with Apple's compiler.

## For the PS5 Builder page

After the steps above, a PS5 build also needs:

1. The graphics driver: PS5_Mesa, Meson and the packages in `docs/dependencies.md`, then `recompstudio-ps5-runtime/graphics/build-on-mac.sh`. The README there names the folders.
2. The package tools in `ThirdParty/pkg-tools`, next to `ps5-check`: `ultrapack/PS5 UltraPack.app` and `packwright/Packwright.app`.

The page lists each part as present or missing.
