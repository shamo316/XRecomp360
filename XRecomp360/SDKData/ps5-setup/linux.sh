#!/bin/bash
# The steps of the setup inside the Linux virtual machine. Each can run again after it was stopped half way. usage: linux.sh <step>
# "base" and "compiler" run in the machine's own system, and the others in the x86-64 system that it unpacks.
set -eo pipefail
export DEBIAN_FRONTEND=noninteractive LLVM_VERSION=20.1.8
# Without these, git waits for ever when the connection is lost in the middle of a download.
export GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60 GIT_TERMINAL_PROMPT=0

again() { # Tries a download up to four times, because a connection can be gone for a moment, as after the Mac slept.
  local pause
  for pause in ${PAUSES:-5 15 30}; do ! "$@" || return 0; echo "Trying again in $pause seconds"; sleep "$pause"; done
  "$@"
}

# apt-get itself only warns when a list cannot be downloaded, and then does not know the packages.
lists() { again apt-get update -q -o APT::Update::Error-Mode=any -o Acquire::Retries=5; }

base() { # The Intel system in /x64. start.sh makes it usable.
  [ ! -d /x64 ] || { ! grep -q " /x64/" /proc/mounts || { echo "The x86-64 system is in use"; exit 1; }; rm -rf --one-file-system /x64; }
  rm -rf /x64.new; mkdir /x64.new; tar xzf /shared/setup/base.tar.gz -C /x64.new; mv /x64.new /x64
}

packages() {
  # A run that was stopped can leave packages half installed.
  dpkg --configure -a
  lists
  apt-get install -y -q -o Acquire::Retries=5 clang-20 lld-20 llvm-20-dev libc++-20-dev libc++abi-20-dev cmake ninja-build make python3 wget xz-utils git file \
    libgtk-3-dev libx11-xcb-dev libxss-dev libwayland-dev libwayland-bin wayland-protocols libxkbcommon-dev libdecor-0-dev libasound2-dev libpulse-dev libpipewire-0.3-dev libstdc++-14-dev
  apt-get install -y -q -o Acquire::Retries=5 --no-install-recommends glslang-tools python3-mako python3-yaml python3-packaging libclang-20-dev libclang-cpp20-dev \
    libclc-20-dev libllvmspirvlib-20-dev spirv-tools bison flex pkg-config zlib1g-dev patch procps
  apt-get clean
}

get() { # folder, address, commit. Git checks every file against the commit.
  [ "$(cat "$1.commit" 2>/dev/null)" != "$3" ] || [ ! -d "$1" ] || { echo "$2 is there"; return 0; }
  echo "Getting $2 at $3"
  rm -rf "$1" "$1.commit" "$1.new"; git init -q "$1.new"; again git -C "$1.new" fetch -q --depth 1 "$2" "$3"; git -C "$1.new" -c advice.detachedHead=false checkout -q FETCH_HEAD
  [ "$(git -C "$1.new" rev-parse HEAD)" = "$3" ] || { echo "$2 is not at the expected commit"; return 1; }
  if [ -f "$1.new/.gitmodules" ]; then
    again git -C "$1.new" submodule -q update --init --recursive --depth 1 --jobs 4
    ! git -C "$1.new" submodule status --recursive | grep -v '^ ' || { echo "A part of $2 is not at the expected commit"; return 1; }
  fi
  # The history takes room. The small .git files of the submodules stay, because ReXGlue's build looks for them.
  rm -rf "$1.new/.git"
  mv "$1.new" "$1"; echo "$3" > "$1.commit"
}

sources() { # the commits come from the app
  git config --global --replace-all safe.directory '*'; mkdir -p /root/radv
  local jobs=() failed=0 job
  get /root/payload https://github.com/ps5-payload-dev/sdk "$PAYLOAD_COMMIT" & jobs+=($!)
  get /root/radv/src https://github.com/mihawk-99/PS5_Mesa "$MESA_COMMIT" & jobs+=($!)
  get /root/ps5-vulkan https://github.com/mihawk-99/PS5_Vulkan "$VULKAN_COMMIT" & jobs+=($!)
  for job in "${jobs[@]}"; do wait "$job" || failed=1; done
  [ $failed = 0 ] || { echo "Not all source code could be downloaded"; exit 1; }
  echo "$MESA_COMMIT" > /root/radv/src/.revision
  rm -rf /root/meson; mkdir /root/meson; tar xzf /shared/setup/meson.tar.gz -C /root/meson --strip-components 1
}

toolkit() {
  rm -rf /root/ps5sdk; cd /root/payload
  make clean > /dev/null 2>&1 || true
  make DESTDIR=/root/ps5sdk install
}

cxx() {
  # The toolkit's own libcxx.sh, with LLVM 20.1.8 unpacked and patched here instead of 18.1.8 downloaded.
  local source=/root/llvm/llvm-project-$LLVM_VERSION.src file
  rm -rf /root/llvm; mkdir -p /root/llvm; echo "Unpacking LLVM"; tar xf /shared/setup/llvm.tar.xz -C /root/llvm
  # FreeBSD 11, which the PS5 headers come from, has no copy_file_range.
  file=$source/libcxx/src/filesystem/operations.cpp
  sed -i 's/^#elif defined(__FreeBSD__)$/#elif defined(__FreeBSD__) \&\& !defined(__PROSPERO__)/' "$file"; grep -q '!defined(__PROSPERO__)' "$file"
  cd /root/payload
  sed -e "s/LLVM_VER=\"18.1.8\"/LLVM_VER=\"$LLVM_VERSION\"/" -e 's#^wget -O.*#true#' -e '/LLVM_URL\/llvmorg/d' -e 's#^tar xf.*#ln -s /root/llvm/llvm-project-$LLVM_VER.src $TEMPDIR/#' \
    -e "s/^\\\${MAKE} -C/\${MAKE} -k -j$(nproc) -C/" libcxx.sh > libcxx20.sh
  PS5_PAYLOAD_SDK=/root/ps5sdk bash libcxx20.sh
  for file in libc++.a libc++abi.a libc++experimental.a libunwind.a; do [ -f "/root/ps5sdk/target/lib/$file" ] || { echo "$file was not made"; exit 1; }; done
  rm -rf /root/llvm
}

rexglue() { # The scripts of the PS5 runtime look in /root/sdk-<version>.
  local folder=/root/sdk-$REXGLUE_VERSION old
  git config --global --replace-all safe.directory '*'
  get "$folder" https://github.com/rexglue/rexglue-sdk "$REXGLUE_COMMIT"
  # Older versions that this setup got. Without the file with the commit it was somebody else.
  for old in /root/sdk /root/sdk-*; do [ "$old" = "$folder" ] || [ ! -f "$old.commit" ] || rm -rf "$old" "$old.commit"; done
}

compiler() { # The same Clang for ARM in the machine's own system. It needs no translation. start.sh shows it to the x86-64 system, which compiles the games with it.
  local folder=/usr/lib/llvm-20 name
  dpkg --configure -a
  lists
  apt-get install -y -q -o Acquire::Retries=5 --no-install-recommends clang-20 lld-20 llvm-20
  apt-get clean
  for name in clang ld.lld llvm-ar llvm-ranlib llvm-nm llvm-objcopy llvm-config; do [ -x "$folder/bin/$name" ] || { echo "$name for ARM was not installed"; exit 1; }; done
}

converter() { # A newer converter than the one in PS5_Vulkan: it can also make the module that a small update of a game is.
  # Of its source only these files and the licence are downloaded. The app knows what 65, 69 and 70 mean.
  local folder=/root/ps5-converter name files=(LICENSE)
  for name in $CONVERTER_FILES; do files+=("tooling/native/$name"); done
  rm -rf "$folder.new"; git init -q "$folder.new"; cd "$folder.new"
  git remote add origin https://github.com/mpereiraesaa/ps5-native-app-boilerplate
  part() { git fetch -q --depth 1 --filter=blob:none origin "$CONVERTER_COMMIT" && git checkout -q FETCH_HEAD -- "${files[@]}"; }
  again part || { echo "The tool for small updates could not be downloaded"; exit 69; }
  [ "$(git rev-parse FETCH_HEAD)" = "$CONVERTER_COMMIT" ] || { echo "The converter is not at the expected commit"; exit 65; }
  mv tooling/native source; rm -rf tooling .git
  [ "$(cd source && cat $CONVERTER_FILES | sha256sum | cut -d' ' -f1)" = "$CONVERTER_SHA256" ] || { echo "The converter's source is not the expected one"; exit 65; }
  clang++-20 -std=c++20 -O2 source/*.cpp -lz -o module-tool || { echo "The tool for small updates could not be built"; exit 70; }
  rm -rf "$folder"; mv "$folder.new" "$folder"; echo "The converter for small updates is ready"
}

case "$1" in base|packages|sources|toolkit|cxx|rexglue|compiler|converter) "$1" ;; *) echo "There is no step $1"; exit 64 ;; esac
