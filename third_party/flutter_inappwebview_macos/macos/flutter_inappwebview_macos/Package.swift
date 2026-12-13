// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "flutter_inappwebview_macos",
  platforms: [
    .macOS("12.0")
  ],
  products: [
    .library(name: "flutter-inappwebview-macos", targets: ["flutter_inappwebview_macos"])
  ],
  dependencies: [],
  targets: [
    .target(
      name: "OrderedSet",
      dependencies: []
    ),
    .target(
      name: "flutter_inappwebview_macos",
      dependencies: ["OrderedSet"],
      resources: [
        .process("Resources/PrivacyInfo.xcprivacy")
      ]
    ),
  ]
)
