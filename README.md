# Site Tape

An iPhone app for measuring an outdoor site with ARKit (LiDAR mesh when the phone has it).
Drop named pins on the ground, read live distances, see a top-down plan, and export JSON + PNG.
Area mode: walk the corners of a surface (a poured slab, a section of street) to get its
area in m², measured along the slope. Saved areas are listed, added up, and multiplied by a
price per m². The area maths lives in `Sources/Geometry.swift` and is checked in CI by
`Tests/main.swift`.

Scan mode: walk the site with the LiDAR on and keep a coloured point cloud of everything within
about 5 m (ground, grass, rocks, slopes). Each scan saves as a PLY file with the walk path; the
Scans screen shows it in 3D and as a top-down picture with any pads from the same session, and
exports PLY + PNG + JSON. Storage and the top-down raster are in `Sources/PointCloud.swift`
(checked in CI); depth capture is in `Sources/ScanCapture.swift`.

Built by GitHub Actions (`.github/workflows/ios.yml`): XcodeGen generates the project from
`project.yml`, then an unsigned compile, then a signed archive uploaded to TestFlight.

Signing secrets (names only): APP_STORE_CONNECT_KEY_ID, APP_STORE_CONNECT_ISSUER_ID,
APP_STORE_CONNECT_PRIVATE_KEY, IOS_DIST_CERT_P12, IOS_DIST_CERT_PASSWORD, IOS_PROVISIONING_PROFILE.
The profile must be an App Store profile named "Site Tape App Store CI" for xyz.empowertours.sitetape.
