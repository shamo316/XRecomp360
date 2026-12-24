set -e
export DEBIAN_FRONTEND=noninteractive
uname -m; apt-get update -qq; SECONDS=0
apt-get install -y -qq clang-20 lld-20 llvm-20-dev libc++-20-dev libc++abi-20-dev cmake ninja-build make python3 wget xz-utils git strace file libgtk-3-dev libx11-xcb-dev libxss-dev libwayland-dev libwayland-bin wayland-protocols libxkbcommon-dev libdecor-0-dev libasound2-dev libpulse-dev libpipewire-0.3-dev libstdc++-14-dev > /shared/apt.log 2>&1 || { tail -20 /shared/apt.log; exit 1; }
echo "packages ${SECONDS}s"; du -sh /var/cache/apt/archives; clang-20 --version | head -2; cmake --version | head -1
