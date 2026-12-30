import Foundation

/// What the setup gets, from where, and under which licence. The app contains none of it. Everything comes from its own publisher,
/// and is compared with a checksum or commit that was written down here on 24 December 2026.
public enum PS5SetupCatalog {
    public struct File: Sendable, Equatable {
        public let url: URL
        public let bytes: Int64
        public let sha256: String

        public init(url: URL, bytes: Int64, sha256: String) {
            self.url = url
            self.bytes = bytes
            self.sha256 = sha256
        }

        var name: String { url.lastPathComponent }
    }

    public struct Part: Sendable, Equatable, Identifiable {
        public let title: String
        public let use: String
        public let licence: String
        public let page: URL

        public var id: String { title }
    }

    static let lima = file("https://github.com/lima-vm/lima/releases/download/v2.3.1/lima-2.3.1-Darwin-arm64.tar.gz", 52_824_492, "79d2b6c357cfd1c4a93ead440d7f545c5b5e159d1c2090c4a2b418cfa4198bc1")
    static let ultraPack = file("https://github.com/knutwurst/ps5-ultrapack/releases/download/v3.0.0/PS5-UltraPack-3.0.0-macos-arm64.zip", 76_149_524, "b90b51d7f70a0d38a64bf080d12de79c0145f315c9777985c76f3f1aeedcd515")
    static let packwright = file("https://github.com/itsmemac/Packwright/releases/download/v1.5.3/Packwright-v1.5.3-macos-arm64.dmg", 53_239_963, "cdd60455d712dce09d5c85964fa8e11256d175b66204ffe69c0cb9d1f238dc4c")
    static let linuxImage = file("https://cloud-images.ubuntu.com/releases/noble/release-20261213/ubuntu-24.04-server-cloudimg-arm64.img", 604_539_392, "ea34206e23c020547e9545654f3ac9369bfd6e02b5d29e0686b143a14cbe73a7")
    static let linuxBase = file("https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-amd64.tar.gz", 30_028_293, "e77b6f10c2590cef872b33ee9f635a0e3fd1f57fb074c0e52b5c7f56147a0c86")
    static let llvm = file("https://github.com/llvm/llvm-project/releases/download/llvmorg-20.1.8/llvm-project-20.1.8.src.tar.xz", 147_242_952, "6898f963c8e938981e6c4a302e83ec5beb4630147c7311183cf61069af16333d")
    static let meson = file("https://github.com/mesonbuild/meson/releases/download/1.6.1/meson-1.6.1.tar.gz", 2_276_144, "1eca49eb6c26d58bbee67fd3337d8ef557c0804e30a6d16bfdf269db997464de")
    static let cmake = file("https://github.com/Kitware/CMake/releases/download/v4.5.2/cmake-4.5.2-macos-universal.tar.gz", 92_800_526, "55d0cc30ab949dfa074a84cce5b90b45554ed035e032cd6470bc8dae09e86778")
    static let ninja = file("https://github.com/ninja-build/ninja/releases/download/v1.13.2/ninja-mac.zip", 314_051, "c99048673aa765960a99cf10c6ddb9f1fad506099ff0a0e137ad8960a88f321b")

    /// The names that `linux.sh` uses. Git checks the source code against these commits. The one of ReXGlue has a step of its own.
    static let commits = [
        "PAYLOAD_COMMIT": "dfcd88c5b30c6afd60a8ee771e46fef23e6a6aa0",
        "MESA_COMMIT": "25771336e69cad54f8d8a6dacdfa198fd00cf9a9",
        "VULKAN_COMMIT": "7f492b4c6f67a4e8c8c67a4272cfeef22abea9cc",
    ]

    /// Only for small updates, so it is not among the ones above: a setup without it can make every package.
    static let converter = [
        "CONVERTER_COMMIT": "30597512539e7edfde079cbcaf4a626bc0a948c5",
        "CONVERTER_FILES": "elf_object.cpp elf_object.hpp hash.hpp native_app_builder.cpp sce_module_writer.cpp sce_module_writer.hpp self_container.cpp self_container.hpp",
        "CONVERTER_SHA256": "74b4b51fd630fff9f203ba57417de4e74b1a6f4ff7be8edb3e730503174915dd",
    ]
    static var converterStamp: String { "1 \(converter["CONVERTER_COMMIT"]!)" }

    static let macTools: [File] = [lima, ultraPack, packwright]
    static let buildTools: [File] = [cmake, ninja]

    /// For the page, so that a person sees it all before anything is downloaded.
    public static let parts: [Part] = [
        part("Lima 2.3.1", "Runs a small Linux system on this Mac", "Apache-2.0", "https://github.com/lima-vm/lima"),
        part("Ubuntu 24.04 and its packages", "The Linux system, with the Clang 20 compiler", "Each package has its own", "https://ubuntu.com"),
        part("ps5-payload-sdk", "The open homebrew toolkit for the PS5", "GPL-3.0-or-later", "https://github.com/ps5-payload-dev/sdk"),
        part("LLVM 20.1.8", "The C++ library for the PS5", "Apache-2.0 with LLVM exception", "https://github.com/llvm/llvm-project"),
        part("PS5_Mesa", "The graphics driver", "MIT, and others in Mesa", "https://github.com/mihawk-99/PS5_Mesa"),
        part("PS5_Vulkan", "Turns a program into the form that the PS5 starts", "GPL-3.0-or-later", "https://github.com/mihawk-99/PS5_Vulkan"),
        part("ps5-native-app-boilerplate", "Turns a program into a small game update", "GPL-3.0-or-later", "https://github.com/mpereiraesaa/ps5-native-app-boilerplate"),
        part("ReXGlue \(SDKCatalog.current.version) source", "Runs the recompiled game", "BSD-3-Clause", "https://github.com/rexglue/rexglue-sdk"),
        part("Meson 1.6.1", "Builds the graphics driver", "Apache-2.0", "https://github.com/mesonbuild/meson"),
        part("PS5 UltraPack 3.0.0", "Makes the .pkg", "GPL-3.0-or-later", "https://github.com/knutwurst/ps5-ultrapack"),
        part("Packwright 1.5.3", "Checks the .pkg", "GPL-3.0", "https://github.com/itsmemac/Packwright"),
    ]

    private static func file(_ url: String, _ bytes: Int64, _ sha256: String) -> File { File(url: URL(string: url)!, bytes: bytes, sha256: sha256) }
    private static func part(_ title: String, _ use: String, _ licence: String, _ page: String) -> Part { Part(title: title, use: use, licence: licence, page: URL(string: page)!) }
}
