# idevice source and build record

## Source

- Upstream: https://github.com/jkcoxson/idevice.git
- Commit: `e98264c4194e6980173c576ac79a58adce95492b`
- Upstream license: MIT, preserved in `LICENSE.idevice.txt`
- Aurora source changes: `aurora-ios.patch`
- Dependency resolution: `Cargo.lock`
- Dependency licenses and notices: `LICENSES.txt`

The source commit, lock file and patch are the source of truth. The checked-in
header and static library are build artifacts produced from that combination.

## Build

Requirements:

- macOS with Xcode 26.6 and iPhoneOS 26.5 SDK
- Rust 1.93.1 with the `aarch64-apple-ios` target
- Git access to the upstream repository and Cargo registry

Run from the repository root:

```sh
scripts/build-idevice.sh
```

The script checks out the fixed commit in the ignored
`Vendor/idevice/.build/source` directory, restores the fixed lock file, applies
the patch, builds with `--locked`, verifies the expected C symbols, and replaces
`libidevice_ffi.a` and `idevice.h` together. Set `IDEVICE_BUILD_DIR` to use a
different disposable checkout. The script owns and resets that checkout. Rust
and C source paths are remapped so the archive does not disclose the builder's
local user or temporary directories.

Build target and feature set:

```text
target: aarch64-apple-ios
minimum deployment target: iOS 17.0
profile: release
default features: disabled
features: ring,remote_pairing,tunnel_tcp_stack,dvt,location_simulation,afc,installation_proxy,misagent,heartbeat,pair
```

Aurora Location itself has an iOS 18.0 deployment target. The library's lower
minimum target is compatible with that application target.

## Aurora patch scope

The patch supplies the C ABI needed by Aurora Location:

- A single cancellable pairable-host accept operation with a 180-second bound.
- Callbacks for the PIN, Bonjour TXT data/listening port, and relay connection.
- Pairing-file serialization with ownership safe across the C boundary.
- Bounded remote-pairing tunnel, RSD and DVT location operations.
- VPN-free local-loopback transport for loopback targets on iOS (IPv4-mapped IPv6 on lo0 sourced from Wi-Fi/Personal Hotspot interface; technique from zhosix/ldprobe, adapted from the approach documented by LiveContainer-BuiltInJIT), with per-strategy RPPairing handshake retry and tunnel reconnect.
- DVT set and clear calls that do not wait for replies those methods do not send.
- Borrowed ownership for the location client/server relationship.
- Removal of private pairing-key logging.
- Cap CoreDeviceProxy TCP adapter MSS at `min(MTU, 8192) - 60` (same as SideInstaller/upstream edf2587), preventing large AFC uploads over the direct tunnel from stalling after the initial burst when the reported tunnel MTU is much larger than the iPhone accepts.
- Build includes heartbeat and classic lockdown pairing FFI (`heartbeat_*`, `lockdownd_pair`) so 6.x can use the VPN-free lockdownd → CoreDeviceProxy → RSD route.

The process-wide pairing slot intentionally matches the app's single pairing
screen. Concurrent pairing sessions require a future session-handle ABI.

All callbacks from `aurora_pairable_host_accept` finish before that function
returns. Callback strings are borrowed only for the duration of the callback and
must be copied by the caller. Returned errors and handles use the matching free
functions declared in `idevice.h`.

## Recorded artifacts

Rebuilt on 2026-12-25 with Xcode 27.3, iPhoneOS 27.3 SDK and Rust 1.93.1 (crates.io mirror used for fetching):

```text
735ead5f87f6b44b2ba033abfef3159e0d27dbf7a1bad44da4a305378e4f1131  Cargo.lock
59fe990e8fa5a240399aafeb44c6ca926df7dfa5bc9b75e3ff250ca85f9cb078  aurora-ios.patch
6c42d428dd8a820d5ab073d472c41d1d10aa4cb62fcd609848bdff6b72e5506d  idevice.h
b55fab2de077949bc299f17665ae4589775d32426fc348ea1377062f3f4f7d90  libidevice_ffi.a
d98e25796e1135d892d81e6922a61e78e82b3d6c33322112e9eca1e089c7a300  module.modulemap
```

Rebuilt on 2026-12-24 with Xcode 27.3, iPhoneOS 27.3 SDK and Rust 1.93.1 (crates.io mirror used for fetching):

```text
735ead5f87f6b44b2ba033abfef3159e0d27dbf7a1bad44da4a305378e4f1131  Cargo.lock
e6339b592bc76d5c5f26f771839fba70d29668387483ba9ca719bc585ba18849  aurora-ios.patch
6c42d428dd8a820d5ab073d472c41d1d10aa4cb62fcd609848bdff6b72e5506d  idevice.h
58c059824d87f223152c4edeb0dfbea5a935b2b03577db83ab92adc640b8d776  libidevice_ffi.a
d98e25796e1135d892d81e6922a61e78e82b3d6c33322112e9eca1e089c7a300  module.modulemap
```

The archive contains only the arm64 iOS slice. Rust archives are not promised to
be byte-for-byte identical across paths or later toolchain/SDK versions; source,
lock and patch hashes establish the reproducible input.

Rebuilt on 2026-09-17 with the same pinned source, Xcode 27.0, iPhoneOS 27.0 SDK,
and Rust 1.93.1 after adding the synchronous tunnel-stage callback ABI:

```text
735ead5f87f6b44b2ba033abfef3159e0d27dbf7a1bad44da4a305378e4f1131  Cargo.lock
01d7f11701c83ee9e3167bd9376ea2aa9ae70b6bef84f97f651154b6a72c79e0  aurora-ios.patch
6c42d428dd8a820d5ab073d472c41d1d10aa4cb62fcd609848bdff6b72e5506d  idevice.h
eacd72e90c4ce5531e7f8a59e90d2afb7e6cc8f45412729b63ac0839d1a00874  libidevice_ffi.a
d98e25796e1135d892d81e6922a61e78e82b3d6c33322112e9eca1e089c7a300  module.modulemap
```

This rebuild verified the arm64 slice and both `tunnel_create_rppairing` and
`aurora_tunnel_create_rppairing_with_progress` symbols. The new callback is an
optional direct C function pointer receiving only `(uint32_t stage, bool completed)`;
its invocation and lifetime rules are documented in the generated declaration.

Rebuilt on 2026-12-24 with the same pinned source, Cargo.lock, Rust 1.93.1,
Xcode 27.3 and iPhoneOS 27.3 SDK to add the VPN-free local-loopback transport
for loopback targets and the AFC/installation_proxy/misagent services needed
by the 6.0 sideload feature. Recorded artifacts:

```text
e6339b592bc76d5c5f26f771839fba70d29668387483ba9ca719bc585ba18849  aurora-ios.patch
962ffc28def57716b9b0072384c0ca36c4331ba725f9d5395b25c1c31a2e7768  libidevice_ffi.a
6c42d428dd8a820d5ab073d472c41d1d10aa4cb62fcd609848bdff6b72e5506d  idevice.h
```

## Validation record

- Host `cargo check --offline --locked` passed for the exact feature set.
- The repeatable pre-cancellation unit test passed and verified error code 27,
  null output, and release of the single active slot.
- The arm64 iOS release build passed.
- `lipo` verified the arm64 slice.
- `nm` verified the pairing, serialization, tunnel, RSD and location symbols.
- A clang iOS link smoke test passed against the generated header and archive.
- The ABI-equivalent build before local source-path remapping linked in unsigned
  and signed Aurora Location builds. Strict code-sign verification, installation
  and launch on an iOS 27 iPhone passed. Relink validation of the final remapped
  archive is recorded by the app-level build.

Live remote pairing and live DVT set/clear remain device acceptance checks; build,
installation and launch do not establish those protocol outcomes.
