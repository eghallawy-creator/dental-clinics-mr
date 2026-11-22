# Mobile toolchain notices

The upstream projects below are used as build/test tools; their source trees are not vendored into the Dental Clinics MR application. Project-owned configuration and Maestro YAML flows remain in this repository.

| Tool | Pinned version/reference | License / scope |
|---|---|---|
| Flutter SDK | 3.50.1 stable | BSD-3-Clause; shared Android/iOS framework |
| subosito/flutter-action | commit `4cab68ce0f1c7c924f688bff4792e044f1aeb30c` | MIT; installs the pinned Flutter SDK |
| actions/checkout | v4.2.2, commit `11bd71901bbe5b1630ceea73d27597364c9af683` | MIT |
| actions/setup-java | v4.7.1, commit `c5195efecf7bdfc987ee8bae7a71cb8b11521c00` | MIT |
| ruby/setup-ruby | commit `be3c7df29b3349ec6bcfc6b4792f1cf9f5237d18` | MIT |
| android-emulator-runner | commit `ed009f5318f15b1cf93a191b856c4f1748a2d4c1` | MIT |
| actions/upload-artifact | v4.6.2, commit `ea165f8d65b6e75b540449e92b4886f43607fa02` | MIT |
| Fastlane | 2.242.0 | MIT; QA build orchestration only, no store upload |
| Maestro CLI | 2.12.1 | Apache-2.0; release archive SHA-256 `54dbb0716425626604973cbb374c585ca30272375d9ce15177a1152765ddd9d7` |

The workflow installs Maestro from its versioned GitHub release archive and verifies the published SHA-256 digest before extracting it. It does not pipe a mutable install script into the shell.

Retain upstream license notices when redistributing corresponding tool binaries or source. Review the licenses of Flutter plugins and all transitive dependencies in the generated native projects before publishing application binaries. The Flutter application lockfile is included. The Ruby Gemfile.lock and native release projects remain outstanding before a reproducible store release.


PointyCastle 4.0.0 is used at runtime solely for RS256 signature verification against an independently provisioned offline-lease public JWK. It uses the MIT license (Bouncy Castle contributors); the upstream package license is retained by Dart package distribution. No private signing keys are bundled into the app or repository. Tests generate their RSA keys at runtime.
