#!/usr/bin/env python3
"""Generate a dual-target (macOS + iOS) Xcode project for Gogo."""

from __future__ import annotations

import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "macos" / "Gogo"
SRC = ROOT / "Gogo"
SHARED = SRC / "Shared"
MACOS = SRC / "macOS"
IOS = SRC / "iOS"
PROJ = ROOT / "Gogo.xcodeproj"


def uid() -> str:
    return uuid.uuid4().hex[:24].upper()


def swift_files(folder: Path) -> list[Path]:
    if not folder.exists():
        return []
    return sorted(folder.rglob("*.swift"))


def main() -> None:
    shared = swift_files(SHARED)
    mac_only = swift_files(MACOS)
    ios_only = swift_files(IOS)
    mac_sources = shared + mac_only
    ios_sources = shared + ios_only

    mac_info = MACOS / "Info.plist"
    ios_info = IOS / "Info.plist"

    # Stable-ish IDs within one generation
    ids = {k: uid() for k in [
        "project", "mac_target", "ios_target",
        "mac_sources", "mac_frameworks", "mac_resources",
        "ios_sources", "ios_frameworks", "ios_resources",
        "mac_product", "ios_product",
        "group_main", "group_products", "group_src",
        "group_shared", "group_macos", "group_ios",
        "cfg_proj", "cfg_mac", "cfg_ios",
        "dbg_proj", "rel_proj",
        "dbg_mac", "rel_mac", "dbg_ios", "rel_ios",
        "mac_info", "ios_info",
    ]}

    file_refs: dict[Path, str] = {}
    mac_build: dict[Path, str] = {}
    ios_build: dict[Path, str] = {}

    all_swift = sorted(set(mac_sources + ios_sources), key=lambda p: str(p))
    for p in all_swift:
        file_refs[p] = uid()
    for p in mac_sources:
        mac_build[p] = uid()
    for p in ios_sources:
        ios_build[p] = uid()

    file_refs[mac_info] = ids["mac_info"]
    file_refs[ios_info] = ids["ios_info"]

    def rel(p: Path) -> str:
        return p.relative_to(SRC).as_posix()

    # PBXBuildFile
    build_file_lines = []
    for p, bid in mac_build.items():
        build_file_lines.append(
            f"\t\t{bid} /* {p.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_refs[p]} /* {p.name} */; }};"
        )
    for p, bid in ios_build.items():
        build_file_lines.append(
            f"\t\t{bid} /* {p.name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_refs[p]} /* {p.name} */; }};"
        )

    # PBXFileReference
    file_ref_lines = []
    for p in all_swift:
        file_ref_lines.append(
            f"\t\t{file_refs[p]} /* {p.name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {p.name}; sourceTree = \"<group>\"; }};"
        )
    file_ref_lines.append(
        f"\t\t{ids['mac_info']} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; }};"
    )
    file_ref_lines.append(
        f"\t\t{ids['ios_info']} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; }};"
    )
    file_ref_lines.append(
        f"\t\t{ids['mac_product']} /* Gogo.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Gogo.app; sourceTree = BUILT_PRODUCTS_DIR; }};"
    )
    file_ref_lines.append(
        f"\t\t{ids['ios_product']} /* Gogo-iOS.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = \"Gogo-iOS.app\"; sourceTree = BUILT_PRODUCTS_DIR; }};"
    )

    def children_refs(paths: list[Path], extra: list[str] | None = None) -> str:
        lines = [f"\t\t\t\t{file_refs[p]} /* {p.name} */," for p in paths]
        if extra:
            lines.extend(f"\t\t\t\t{e}," for e in extra)
        return "\n".join(lines)

    shared_children = children_refs(shared)
    mac_children = children_refs(mac_only, [f"{ids['mac_info']} /* Info.plist */"])
    ios_children = children_refs(ios_only, [f"{ids['ios_info']} /* Info.plist */"])

    mac_src_build = "\n".join(
        f"\t\t\t\t{mac_build[p]} /* {p.name} in Sources */," for p in mac_sources
    )
    ios_src_build = "\n".join(
        f"\t\t\t\t{ios_build[p]} /* {p.name} in Sources */," for p in ios_sources
    )

    pbx = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_file_lines)}
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
{chr(10).join(file_ref_lines)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{ids['mac_frameworks']} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ids['ios_frameworks']} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{ids['group_main']} = {{
			isa = PBXGroup;
			children = (
				{ids['group_src']} /* Gogo */,
				{ids['group_products']} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{ids['group_products']} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{ids['mac_product']} /* Gogo.app */,
				{ids['ios_product']} /* Gogo-iOS.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
		{ids['group_src']} /* Gogo */ = {{
			isa = PBXGroup;
			children = (
				{ids['group_shared']} /* Shared */,
				{ids['group_macos']} /* macOS */,
				{ids['group_ios']} /* iOS */,
			);
			path = Gogo;
			sourceTree = "<group>";
		}};
		{ids['group_shared']} /* Shared */ = {{
			isa = PBXGroup;
			children = (
{shared_children}
			);
			path = Shared;
			sourceTree = "<group>";
		}};
		{ids['group_macos']} /* macOS */ = {{
			isa = PBXGroup;
			children = (
{mac_children}
			);
			path = macOS;
			sourceTree = "<group>";
		}};
		{ids['group_ios']} /* iOS */ = {{
			isa = PBXGroup;
			children = (
{ios_children}
			);
			path = iOS;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{ids['mac_target']} /* Gogo */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {ids['cfg_mac']} /* Build configuration list for PBXNativeTarget "Gogo" */;
			buildPhases = (
				{ids['mac_sources']} /* Sources */,
				{ids['mac_frameworks']} /* Frameworks */,
				{ids['mac_resources']} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = Gogo;
			productName = Gogo;
			productReference = {ids['mac_product']} /* Gogo.app */;
			productType = "com.apple.product-type.application";
		}};
		{ids['ios_target']} /* Gogo-iOS */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {ids['cfg_ios']} /* Build configuration list for PBXNativeTarget "Gogo-iOS" */;
			buildPhases = (
				{ids['ios_sources']} /* Sources */,
				{ids['ios_frameworks']} /* Frameworks */,
				{ids['ios_resources']} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = "Gogo-iOS";
			productName = "Gogo-iOS";
			productReference = {ids['ios_product']} /* Gogo-iOS.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{ids['project']} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				TargetAttributes = {{
					{ids['mac_target']} = {{
						CreatedOnToolsVersion = 16.0;
					}};
					{ids['ios_target']} = {{
						CreatedOnToolsVersion = 16.0;
					}};
				}};
			}};
			buildConfigurationList = {ids['cfg_proj']} /* Build configuration list for PBXProject "Gogo" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = "zh-Hans";
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
				"zh-Hans",
			);
			mainGroup = {ids['group_main']};
			productRefGroup = {ids['group_products']} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{ids['mac_target']} /* Gogo */,
				{ids['ios_target']} /* Gogo-iOS */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{ids['mac_resources']} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ids['ios_resources']} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{ids['mac_sources']} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{mac_src_build}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ids['ios_sources']} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{ios_src_build}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{ids['dbg_proj']} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				GCC_DYNAMIC_NO_PIC = NO;
				ONLY_ACTIVE_ARCH = YES;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
			}};
			name = Debug;
		}};
		{ids['rel_proj']} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				SWIFT_COMPILATION_MODE = wholemodule;
			}};
			name = Release;
		}};
		{ids['dbg_mac']} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_IDENTITY = "-";
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = 2;
				ENABLE_HARDENED_RUNTIME = NO;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Gogo/macOS/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
				MACOSX_DEPLOYMENT_TARGET = 14.0;
				MARKETING_VERSION = 0.2.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.chenlei.gogo;
				PRODUCT_NAME = Gogo;
				SDKROOT = macosx;
				SUPPORTED_PLATFORMS = macosx;
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		{ids['rel_mac']} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_IDENTITY = "-";
				CODE_SIGN_STYLE = Automatic;
				COMBINE_HIDPI_IMAGES = YES;
				CURRENT_PROJECT_VERSION = 2;
				ENABLE_HARDENED_RUNTIME = NO;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Gogo/macOS/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
				MACOSX_DEPLOYMENT_TARGET = 14.0;
				MARKETING_VERSION = 0.2.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.chenlei.gogo;
				PRODUCT_NAME = Gogo;
				SDKROOT = macosx;
				SUPPORTED_PLATFORMS = macosx;
				SWIFT_VERSION = 5.0;
			}};
			name = Release;
		}};
		{ids['dbg_ios']} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 2;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Gogo/iOS/Info.plist;
				IPHONEOS_DEPLOYMENT_TARGET = 17.0;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 0.2.0;
				PRODUCT_BUNDLE_IDENTIFIER = "com.chenlei.gogo.ios";
				PRODUCT_NAME = "Gogo-iOS";
				SDKROOT = iphoneos;
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				SUPPORTS_MACCATALYST = NO;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Debug;
		}};
		{ids['rel_ios']} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 2;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = Gogo/iOS/Info.plist;
				IPHONEOS_DEPLOYMENT_TARGET = 17.0;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 0.2.0;
				PRODUCT_BUNDLE_IDENTIFIER = "com.chenlei.gogo.ios";
				PRODUCT_NAME = "Gogo-iOS";
				SDKROOT = iphoneos;
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				SUPPORTS_MACCATALYST = NO;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{ids['cfg_proj']} /* Build configuration list for PBXProject "Gogo" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ids['dbg_proj']} /* Debug */,
				{ids['rel_proj']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{ids['cfg_mac']} /* Build configuration list for PBXNativeTarget "Gogo" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ids['dbg_mac']} /* Debug */,
				{ids['rel_mac']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{ids['cfg_ios']} /* Build configuration list for PBXNativeTarget "Gogo-iOS" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ids['dbg_ios']} /* Debug */,
				{ids['rel_ios']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */
	}};
	rootObject = {ids['project']} /* Project object */;
}}
"""

    PROJ.mkdir(parents=True, exist_ok=True)
    (PROJ / "project.pbxproj").write_text(pbx)

    scheme_dir = PROJ / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)

    def write_scheme(name: str, target_id: str, product: str) -> None:
        (scheme_dir / f"{name}.xcscheme").write_text(
            f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "{product}"
               BlueprintName = "{name}"
               ReferencedContainer = "container:Gogo.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{product}"
            BlueprintName = "{name}"
            ReferencedContainer = "container:Gogo.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""
        )

    write_scheme("Gogo", ids["mac_target"], "Gogo.app")
    write_scheme("Gogo-iOS", ids["ios_target"], "Gogo-iOS.app")

    # Silence unused helper warning in linters
    _ = rel
    print(f"Wrote {PROJ}")
    print(f"  macOS sources: {len(mac_sources)}")
    print(f"  iOS sources:   {len(ios_sources)}")


if __name__ == "__main__":
    main()
