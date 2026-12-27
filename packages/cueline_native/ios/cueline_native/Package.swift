// swift-tools-version: 5.9
// CueLine 原生插件（iOS）— Swift Package Manager 清单（Flutter 3.50 SPM 集成；与 file_selector_ios 同结构）

import PackageDescription

let package = Package(
  name: "cueline_native",
  platforms: [
    .iOS("17.0")
  ],
  products: [
    .library(name: "cueline-native", targets: ["cueline_native"])
  ],
  dependencies: [],
  targets: [
    .target(
      name: "cueline_native",
      dependencies: [],
      path: "Sources/cueline_native"
    )
  ]
)
