set -e
# The toolkit's own libcxx.sh, with LLVM 20.1.8 unpacked and patched here instead of 18.1.8 downloaded.
rm -rf /root/llvm; mkdir -p /root/llvm; tar xf /shared/llvm-20.1.8.tar.xz -C /root/llvm
F=/root/llvm/llvm-project-20.1.8.src/libcxx/src/filesystem/operations.cpp
# FreeBSD 11, which the PS5 headers come from, has no copy_file_range.
sed -i 's/^#elif defined(__FreeBSD__)$/#elif defined(__FreeBSD__) \&\& !defined(__PROSPERO__)/' $F; grep -n PROSPERO $F
cd /root/payload
sed -e 's/LLVM_VER="18.1.8"/LLVM_VER="20.1.8"/' -e 's#^wget -O.*#true#' -e '/LLVM_URL\/llvmorg/d' -e 's#^tar xf.*#ln -s /root/llvm/llvm-project-$LLVM_VER.src $TEMPDIR/#' -e 's/^\${MAKE} -C/${MAKE} -k -j8 -C/' libcxx.sh > libcxx20.sh; diff libcxx.sh libcxx20.sh || true
SECONDS=0; PS5_PAYLOAD_SDK=/root/ps5sdk bash libcxx20.sh > /shared/libcxx.log 2>&1 || { grep -E " error: " /shared/libcxx.log | sort | uniq -c | head -20; exit 1; }
echo "C++ library ${SECONDS}s"; find /root/ps5sdk -name 'libc++*.a' -o -name libunwind.a | xargs ls -lL
