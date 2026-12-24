# ReXGlue as one program: Linux prototype

Links ReXGlue 0.15.0, every module it normally loads at run time and one recompiled executable into a single program. The SDK source is not edited. Nothing here is for a console: it makes Linux programs only.

Needs Linux x86-64, Clang and lld 20, CMake 3.25, Ninja, the SDK source at `0a5135fa` with submodules, and the SDK's Linux packages. Use a separate copy of the SDK source for each build folder, because the SDK writes its libraries into its own `out` folder.

```bash
python3 -I tools/make_threaded_xex.py game/default.xex
rexglue init --project-name threaded --xex-path game/default.xex --project-root project
rexglue codegen project/threaded_manifest.toml
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=clang-20 -DCMAKE_CXX_COMPILER=clang++-20 \
  -DREXSDK_DIR=/path/to/rexglue-sdk \
  -DGENERATED_DIR=$PWD/project/generated/default -DGAME_NAME=threaded
ninja -C build proto
build/proto --game_data_root=game --ui.driver=console --apu.driver=console \
  --hid.drivers=console --gpu.driver=null --log.level=debug
```

It prints `proto: worker joined, sum 500500, language 1` and then waits. Stop it with Ctrl+C. The normal SDK build waits at the same point.

| Option | Use |
|---|---|
| `-DPROTO_SDL=OFF -DPROTO_VULKAN=OFF -DPROTO_FULLY_STATIC=ON` | No shared libraries at all |
| `-DCMAKE_CXX_FLAGS="-femulated-tls -fno-stack-protector -fno-plt"`, and the same for C | Three of the compiler settings the PS5 reference uses |

| File | Content |
|---|---|
| `src/main.cpp` | Hands the linked modules to the SDK through its own hooks |
| `src/stub_drivers.cpp` | Example screen, sound and controller drivers that use no system library |
| `src/emulated_tls_once.cpp` | Needed only with emulated thread-local storage and a normal libstdc++ |
| `tools/make_threaded_xex.py` | Writes the made-up test program. No game data |
| `tools/ps5_syntax_check.py` | Asks Clang which SDK files it accepts for the PS5 target. It writes no program |
