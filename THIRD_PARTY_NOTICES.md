# Third-party notices / إشعارات تراخيص البرمجيات

The following are **real integrated runtime dependencies**, not recommendations or downloaded GPL source trees. Preserve this notice when distributing the application; verify transitive dependencies too.

## React Advanced Odontogram 2.8.0
- Source: https://github.com/ZoliQua/React-Advanced-Odontogram
- Role: apps/odontogram_web
- License: MIT

MIT License

Copyright (c) 2026 Zoltán Dul

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


## Drift 2.35.4
- Source: https://github.com/simolus3/drift
- Role: apps/clinic_app/lib/offline_demo_db.dart
- License: MIT

MIT License

Copyright (c) 2019 Simon Binder

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


## Firely .NET SDK / Hl7.Fhir.R4 6.8.0
- Source: https://github.com/FirelyTeam/firely-net-sdk
- Role: backend/Dental.Api/FhirPreviewEndpoints.cs
- License: BSD-3-Clause

BSD 3-Clause License

Copyright (c) 2013-2024, HL7, Firely (info@fire.ly), Microsoft Open Technologies 
and contributors. See the file CONTRIBUTORS for details

All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice, this
   list of conditions and the following disclaimer in the documentation and/or
   other materials provided with the distribution.

3. Neither the name of Firely nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.


## Finbuckle.MultiTenant 10.2.0
- Source: https://github.com/Finbuckle/Finbuckle.MultiTenant
- NuGet packages: `Finbuckle.MultiTenant.AspNetCore` and `Finbuckle.MultiTenant.EntityFrameworkCore`, both pinned to 10.2.0.
- Role: `backend/Dental.Api` signed `clinic_id` claim resolution and EF Core global filters for clinic-owned entities.
- License: Apache-2.0; full text at `third_party/licenses/FINBUCKLE_APACHE_2.0.txt`.
- The supplied HEAD source archive targets .NET 11 and was not copied. The app uses the published .NET 10-compatible v10.2.0 packages.
- The upstream NuGet notice says its .NET 11/v11+ Open Source Maintenance Fee does not apply to v10; verify current terms before upgrading major versions.
- No Finbuckle source files were vendored into this repository.

## No GPL source imported

Apexo, OpenEMR, and ERPNext were studied as references, but no substantial GPL-3.0 code was copied to this branch. Original Dental MR application source remains distinct.

## SeaweedFS 4.54 (external S3-compatible object storage service)
- Source: https://github.com/seaweedfs/seaweedfs
- Runtime image: `chrislusf/seaweedfs:4.54` in the synthetic lab; production must pin and verify an OCI digest.
- Role: `infra/seaweedfs-lab` and `backend/Dental.Api/MedicalObjectStorage.cs` private medical object storage prototype.
- License: Apache-2.0; full text: `third_party/licenses/APACHE_2.0.txt`.
- The user-supplied `seaweedfs 2.zip` source snapshot is not vendored into this repository. Its SHA-256 is recorded in `docs/SEAWEEDFS_MEDICAL_STORAGE.md`; the archive did not contain an authenticated Git commit SHA. The runtime image is pulled from the upstream project.
- No separate upstream NOTICE file was present at tag 4.54. Re-check upstream LICENSE/NOTICE and bundled dependencies before redistributing the container image or a modified build.

## AWS SDK for .NET — AWSSDK.S3 4.0.104.12
- Source: https://github.com/aws/aws-sdk-net
- NuGet package: `AWSSDK.S3` pinned to 4.0.104.12.
- Role: backend-only S3-compatible client; credentials are never sent to Flutter/web clients.
- License: Apache-2.0; full text: `third_party/licenses/APACHE_2.0.txt`.

## No GPL application source copied

Apexo, OpenEMR, and ERPNext were studied as references, but no substantial GPL-3.0 application code was copied to this branch. Original Dental MR application source remains distinct.

## ClamAV 1.4.3 (external malware-scanning service)
- Source: https://github.com/Cisco-Talos/clamav
- Container image: `clamav/clamav:1.4.3`; pulled as a separate service by the development Compose file and CI workflow.
- Role: backend-only antivirus scanning of synthetic medical-file uploads via clamd INSTREAM.
- License: GPL-2.0-or-later. ClamAV source and binaries are not vendored into this repository; the container is pulled from the upstream image registry. If redistributing the image or a modified ClamAV build, provide the corresponding source and comply with the applicable GPL terms.
- TCP is unencrypted and must remain on loopback for local development or a private service network in production; never expose clamd publicly.


## PowerSync Flutter SDK v2.6.2
- Source: https://github.com/powersync-ja/powersync.dart/tree/main/packages/powersync
- Role: apps/clinic_app/lib/powersync_lab.dart
- License: Apache-2.0. Full license text bundled at third_party/licenses/POWERSYNC_APACHE_2.0.txt.
- This repository uses the SDK for a local-only generated FAKE data lab. Production synchronization, SQLCipher and multi-tenant remote credentials are not configured.


## flutter_secure_storage 11.2.0
- Source: https://github.com/juliansteenbakker/flutter_secure_storage
- Role: apps/clinic_app/lib/session_store.dart
- License: BSD-3-Clause; full license text is in third_party/licenses/FLUTTER_SECURE_STORAGE_BSD_3_CLAUSE.txt.
- Used only for the short-lived JWT access token and API base URL. It does not encrypt the local SQLite clinical database.
- Uploaded source archive commit: 10126973316682dd1bae779d86a91a501359b11b.

## PowerSync Service 1.29.1
- Source: https://github.com/powersync-ja/powersync-service
- Role: optional isolated lab service in infra/powersync-lab/compose.yaml.
- License: Apache-2.0 (upstream service license).
- The container image is pinned to journeyapps/powersync-service:1.29.1; this remains a synthetic-only sandbox. No real clinical tables or device credentials are connected.
- Uploaded source archive commit: b12e7776fd842c58cc774f3af97eb05ffbdb47c5.

## Testcontainers.PostgreSql 4.17.0 (development/test dependency)
- Source: https://github.com/testcontainers/testcontainers-dotnet
- Package: https://www.nuget.org/packages/Testcontainers.PostgreSql/4.17.0
- Role: disposable PostgreSQL 17 integration tests on CI; not included in production runtime.
- License: MIT. The upstream source tree was reviewed, not copied or vendored.
- Copyright (c) 2019–2026 Andre Hofmeister and other authors; license: https://github.com/testcontainers/testcontainers-dotnet/blob/develop/LICENSE


## pgrls 0.57.1 (CI-only PostgreSQL RLS security tooling)
- Source: https://github.com/pgrls/pgrls
- Package: `pgrls==0.57.1` from PyPI; installed only in the PostgreSQL security CI job.
- Role: live-catalog RLS linting and Z3 cross-tenant / write-isolation proofs.
- License: MIT. The uploaded upstream source archive was reviewed; no upstream source was vendored into the application.
- Not included in the production API or mobile/desktop application.

MIT License

Copyright (c) 2026 Dmitry Maranik

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## tusdotnet 2.12.0 (ASP.NET Core resumable-upload protocol)
- Source: https://github.com/tusdotnet/tusdotnet/tree/2d76e71e7cf5bc872a3144a043e999ae10ec471b
- Package: https://www.nuget.org/packages/tusdotnet/2.12.0
- Role: implements the tus 1.0 resumable-upload protocol; uploads are staged on a persistent encrypted volume, scanned, then streamed to SeaweedFS.
- License: MIT. The third-party S3 adapter was deliberately not adopted; the application uses tusdotnet's built-in disk staging store and its own SeaweedFS S3 adapter to avoid the adapter's EUPL copyleft terms.

MIT License

Copyright (c) 2016 Stefan Matsson

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Flutter file_picker 11.0.3
- Package: https://pub.dev/packages/file_picker/versions/11.0.3
- Source: https://github.com/miguelpruivo/flutter_file_picker
- Role: native Android/iOS/Desktop file selection and save dialogs for the medical-file screen.
- License: MIT.

## Dart crypto 3.0.8
- Package: https://pub.dev/packages/crypto/versions/3.0.8
- Source: https://github.com/dart-lang/core/tree/main/pkgs/crypto
- Role: per-chunk SHA-1 tus checksums and streaming SHA-256 source-file verification.
- License: BSD-3-Clause.
