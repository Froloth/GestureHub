#!/usr/bin/env python3
"""Build and sign the GestureHub physical-device XCTest runner.

Generates a throwaway Xcode project under --output (nothing is written next to this script),
runs `xcodebuild build-for-testing` for a generic iOS or watchOS device with your own team and
bundle prefix, verifies the signature, and registers the resulting .xctestrun for GestureKit's
PhysicalXCTestSession.

    python3 PhysicalRunner/prepare.py --platform iOS --team <TEAM_ID> \\
        --bundle-prefix <PREFIX> --output <DIR>

--unsigned compiles without signing (a check that Runner.swift builds); it registers nothing.
"""
import argparse
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

TARGET = "GestureHubRunner"
EXECUTION_ALLOWANCE = 86_400  # Also applied to cached configurations by PhysicalRunnerRegistration.inject.
HERE = Path(__file__).resolve().parent
RUNNER_SOURCE = HERE / "Runner" / "Runner.swift"

# Fixed object identifiers keep the generated project deterministic.
IDS = {
    "project": "6A1E00000000000000000001", "main_group": "6A1E00000000000000000002",
    "runner_group": "6A1E00000000000000000003", "products_group": "6A1E00000000000000000004",
    "source_ref": "6A1E00000000000000000005", "build_file": "6A1E00000000000000000006",
    "product_ref": "6A1E00000000000000000007", "target": "6A1E00000000000000000008",
    "sources_phase": "6A1E00000000000000000009", "project_configs": "6A1E0000000000000000000A",
    "target_configs": "6A1E0000000000000000000B", "project_debug": "6A1E0000000000000000000C",
    "project_release": "6A1E0000000000000000000D", "target_debug": "6A1E0000000000000000000E",
    "target_release": "6A1E0000000000000000000F",
}

PROJECT_SETTINGS = """\
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				IPHONEOS_DEPLOYMENT_TARGET = {ios};
				WATCHOS_DEPLOYMENT_TARGET = {watchos};
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator watchos watchsimulator";
				PRODUCT_NAME = "$(TARGET_NAME)";
				SDKROOT = auto;
				SWIFT_VERSION = 5.0;
				ENABLE_USER_SCRIPT_SANDBOXING = YES;
{extra}"""

TARGET_SETTINGS = """\
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_KEY_CFBundleDisplayName = "GestureHub Runner";
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
					"@loader_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = "{bundle_id}";
				SDKROOT = auto;
				TARGETED_DEVICE_FAMILY = "1,2";
				"TARGETED_DEVICE_FAMILY[sdk=watch*]" = 4;
"""


def config(oid, name, settings):
    return f"""		{oid} /* {name} */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings}			}};
			name = {name};
		}};
"""


def pbxproj(bundle_id, ios, watchos):
    i = IDS
    debug_extra = "\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;\n\t\t\t\tONLY_ACTIVE_ARCH = YES;\n" \
                  "\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-Onone\";\n"
    release_extra = "\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";\n"
    target = TARGET_SETTINGS.format(bundle_id=bundle_id)
    return f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 77;
	objects = {{

/* Begin PBXBuildFile section */
		{i['build_file']} /* Runner.swift in Sources */ = {{isa = PBXBuildFile; fileRef = {i['source_ref']} /* Runner.swift */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{i['source_ref']} /* Runner.swift */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Runner.swift; sourceTree = "<group>"; }};
		{i['product_ref']} /* {TARGET}.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = {TARGET}.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXGroup section */
		{i['main_group']} = {{
			isa = PBXGroup;
			children = (
				{i['runner_group']} /* Runner */,
				{i['products_group']} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{i['runner_group']} /* Runner */ = {{
			isa = PBXGroup;
			children = (
				{i['source_ref']} /* Runner.swift */,
			);
			path = Runner;
			sourceTree = "<group>";
		}};
		{i['products_group']} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{i['product_ref']} /* {TARGET}.xctest */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{i['target']} /* {TARGET} */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {i['target_configs']};
			buildPhases = (
				{i['sources_phase']} /* Sources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = {TARGET};
			productName = {TARGET};
			productReference = {i['product_ref']} /* {TARGET}.xctest */;
			productType = "com.apple.product-type.bundle.ui-testing";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{i['project']} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = YES;
				LastUpgradeCheck = 1600;
			}};
			buildConfigurationList = {i['project_configs']};
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				Base,
				en,
			);
			mainGroup = {i['main_group']};
			minimizedProjectReferenceProxies = 1;
			preferredProjectObjectVersion = 77;
			productRefGroup = {i['products_group']} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{i['target']} /* {TARGET} */,
			);
		}};
/* End PBXProject section */

/* Begin PBXSourcesBuildPhase section */
		{i['sources_phase']} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{i['build_file']} /* Runner.swift in Sources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
{config(i['project_debug'], 'Debug', PROJECT_SETTINGS.format(ios=ios, watchos=watchos, extra=debug_extra))}\
{config(i['project_release'], 'Release', PROJECT_SETTINGS.format(ios=ios, watchos=watchos, extra=release_extra))}\
{config(i['target_debug'], 'Debug', target)}\
{config(i['target_release'], 'Release', target)}\
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{i['project_configs']} = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{i['project_debug']} /* Debug */,
				{i['project_release']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Debug;
		}};
		{i['target_configs']} = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{i['target_debug']} /* Debug */,
				{i['target_release']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Debug;
		}};
/* End XCConfigurationList section */
	}};
	rootObject = {i['project']} /* Project object */;
}}
"""


def scheme():
    ref = f"""            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{IDS['target']}"
               BuildableName = "{TARGET}.xctest"
               BlueprintName = "{TARGET}"
               ReferencedContainer = "container:{TARGET}.xcodeproj">
            </BuildableReference>"""
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "NO" buildForProfiling = "NO"
            buildForArchiving = "NO" buildForAnalyzing = "NO">
{ref}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO" parallelizable = "NO">
{ref}
         </TestableReference>
      </Testables>
   </TestAction>
</Scheme>
"""


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


def configure_runner(xctestrun):
    """Set the allowance on the generated format 1 or 2 targets and return the first runner."""
    # build-for-testing can emit the Xcode defaults even with explicit timeout arguments.
    plist = plistlib.loads(xctestrun.read_bytes())
    if isinstance(plist.get(TARGET), dict):
        targets = [plist[TARGET]]
    else:
        targets = [target for config in plist.get("TestConfigurations", [])
                   for target in config.get("TestTargets", []) if target.get("BlueprintName") == TARGET]
    if not targets:
        raise RuntimeError(f"{xctestrun} has no {TARGET} test target")
    for target in targets:
        target.update(TestTimeoutsEnabled=True, DefaultTestExecutionTimeAllowance=EXECUTION_ALLOWANCE,
                      MaximumTestExecutionTimeAllowance=EXECUTION_ALLOWANCE)
    xctestrun.write_bytes(plistlib.dumps(plist, sort_keys=False))
    return targets[0]


def default_registration(platform):
    name = "physical-runner-watchos.json" if platform == "watchOS" else "physical-runner-ios.json"
    return Path.home() / "Library/Application Support/GestureHub" / name


def write_project(project_dir, bundle_id, args):
    (project_dir / "Runner").mkdir(parents=True)
    shutil.copyfile(RUNNER_SOURCE, project_dir / "Runner" / "Runner.swift")
    xcodeproj = project_dir / f"{TARGET}.xcodeproj"
    schemes = xcodeproj / "xcshareddata" / "xcschemes"
    schemes.mkdir(parents=True)
    (xcodeproj / "project.pbxproj").write_text(pbxproj(bundle_id, args.ios_deployment, args.watchos_deployment))
    (schemes / f"{TARGET}.xcscheme").write_text(scheme())
    return xcodeproj


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--platform", choices=["iOS", "watchOS"], required=True, help="Device platform to build")
    p.add_argument("--team", help="Your Apple development team identifier (10 characters)")
    p.add_argument("--bundle-prefix", required=True, help="Reverse-DNS prefix you own, e.g. com.example")
    p.add_argument("--output", type=Path, required=True, help="Build root on a volume with space for Xcode outputs")
    p.add_argument("--registration", type=Path, help="Where to register the runner (default: ~/Library/Application Support/GestureHub/)")
    p.add_argument("--allow-provisioning-updates", action="store_true", help="Let xcodebuild create or update the provisioning profile")
    p.add_argument("--unsigned", action="store_true", help="Compile only (CODE_SIGNING_ALLOWED=NO); do not register")
    p.add_argument("--dry-run", action="store_true", help="Generate the project and print the build command without building")
    p.add_argument("--ios-deployment", default="17.0")
    p.add_argument("--watchos-deployment", default="10.0")
    args = p.parse_args()

    if not re.fullmatch(r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", args.bundle_prefix):
        p.error("--bundle-prefix must be a reverse-DNS prefix such as com.example")
    if not args.unsigned and not (args.team and re.fullmatch(r"[A-Z0-9]{10}", args.team)):
        p.error("--team must be your 10-character Apple development team identifier (or pass --unsigned)")
    if not re.fullmatch(r"\d+(\.\d+){1,2}", args.ios_deployment):
        p.error("--ios-deployment must be a numeric version such as 17.0")
    if not re.fullmatch(r"\d+(\.\d+){1,2}", args.watchos_deployment):
        p.error("--watchos-deployment must be a numeric version such as 10.0")

    bundle_id = f"{args.bundle_prefix}.{TARGET}"
    root = args.output.expanduser().resolve()
    root.mkdir(parents=True, exist_ok=True)
    build = Path(tempfile.mkdtemp(prefix=f"gesturehub-runner-{args.platform.lower()}-", dir=root))
    xcodeproj = write_project(build / "project", bundle_id, args)
    signing = ["CODE_SIGNING_ALLOWED=NO"] if args.unsigned else ["CODE_SIGN_STYLE=Automatic", f"DEVELOPMENT_TEAM={args.team}"]
    cmd = ["xcodebuild", "-project", str(xcodeproj), "-scheme", TARGET, "-configuration", "Debug",
           "-destination", f"generic/platform={args.platform}", "-derivedDataPath", os.environ.get("GESTUREHUB_RUNNER_DERIVED_DATA", str(build / "DerivedData")),
           f"OBJROOT={build / 'Build/Intermediates.noindex'}", f"SYMROOT={build / 'Build/Products'}",
           f"SHARED_PRECOMPS_DIR={build / 'Build/Intermediates.noindex/PrecompiledHeaders'}",
           f"CLANG_MODULE_CACHE_PATH={build / 'ModuleCache.noindex'}", f"PRODUCT_BUNDLE_IDENTIFIER={bundle_id}",
           "COMPILER_INDEX_STORE_ENABLE=NO", *signing,
           *(["-allowProvisioningUpdates"] if args.allow_provisioning_updates else []), "build-for-testing"]
    registration = (args.registration or default_registration(args.platform)).expanduser()
    if args.dry_run:
        print(json.dumps({"project": str(xcodeproj), "command": cmd, "registration": None if args.unsigned else str(registration)}))
        return

    run(*cmd, stdout=sys.stderr)
    configs = sorted((build / "Build/Products").glob("*.xctestrun"))
    if len(configs) != 1:
        raise RuntimeError(f"expected one .xctestrun under {build / 'Build/Products'}, found {len(configs)}")
    xctestrun = configs[0]
    target = configure_runner(xctestrun)
    host = Path(target["TestHostPath"].replace("__TESTROOT__", str(xctestrun.parent)))
    summary = {"configuration": str(xctestrun), "runner": str(host), "platform": args.platform,
               "hostBundleIdentifier": target.get("TestHostBundleIdentifier")}
    if args.unsigned:
        print(json.dumps(summary | {"signed": False}))
        return

    run("codesign", "--verify", "--deep", "--strict", str(host))
    info = plistlib.loads((host / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != target.get("TestHostBundleIdentifier"):
        raise RuntimeError("XCTest host bundle identifier does not match the run configuration")
    if not (host / "embedded.mobileprovision").is_file():
        raise RuntimeError("The runner has no embedded provisioning profile; check --team and signing in Xcode")

    registration.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = None
    try:
        with tempfile.NamedTemporaryFile("w", dir=registration.parent, delete=False) as tmp:
            tmp_path = tmp.name
            json.dump({"configuration": str(xctestrun), "platform": args.platform, "runner": str(host)}, tmp)
        os.replace(tmp_path, registration)
        tmp_path = None
    finally:
        if tmp_path:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
    print(json.dumps(summary | {"signed": True, "registration": str(registration)}))


if __name__ == "__main__":
    main()
