# Mobile toolchain notices

The following upstream projects are used as build/test tools. Their full source trees are not vendored into the Dental Clinics MR application; only project-owned configuration and Maestro YAML flows are maintained here.

| Tool | Upstream | License | Use |
|---|---|---|---|
| Flutter SDK | https://github.com/flutter/flutter | BSD-3-Clause | Shared Android/iOS app framework, installed by CI |
| Flutter Action | https://github.com/subosito/flutter-action | MIT | Installs Flutter in GitHub Actions; pinned to commit `4cab68ce0f1c7c924f688bff4792e044f1aeb30c` |
| Fastlane 2.242.0 | https://github.com/fastlane/fastlane | MIT | Orchestrates QA build commands; no store upload configured |
| Maestro | https://github.com/mobile-dev-inc/Maestro | Apache-2.0 | Installs and runs cross-platform UI smoke tests |

Retain upstream license notices when redistributing any corresponding tool binaries or source. Also review the licenses of Flutter plugins and all transitive dependencies in the generated native projects before publishing application binaries.
