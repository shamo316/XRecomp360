set -e
cp -r /shared/rexglue-sdk /root/sdk; git config --global --add safe.directory '*'
cp -r /shared/static-prototype /root/proto; cd /root/proto
SECONDS=0
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang-20 -DCMAKE_CXX_COMPILER=clang++-20 -DREXSDK_DIR=/root/sdk -DGENERATED_DIR=$PWD/project/generated/default -DGAME_NAME=threaded > /shared/configure.log 2>&1 || { tail -20 /shared/configure.log; exit 1; }
echo "configure ${SECONDS}s"; SECONDS=0
( while sleep 2; do awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{print int((t-a)/1024)}' /proc/meminfo; done ) > /shared/mem.txt & M=$!
ninja -C build proto > /shared/build.log 2>&1 || { kill $M; grep -m5 -A8 -E "error|FAILED" /shared/build.log; tail -5 /shared/build.log; exit 1; }
kill $M; echo "build ${SECONDS}s, most memory in use $(sort -n /shared/mem.txt | tail -1) MB"
file build/proto; ls -l build/proto; du -sh build
