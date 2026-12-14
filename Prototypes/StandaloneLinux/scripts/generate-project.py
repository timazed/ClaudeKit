#!/usr/bin/env python3
"""Generate the physical iPhone project with the bundled Linux guest and interpreter."""
from pathlib import Path
import hashlib
import json

root = Path(__file__).resolve().parents[1]
project = root / 'LinuxLab.xcodeproj'
schemes = project / 'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
objects = {}


def ref(name):
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()


def add(key, isa, **fields):
    objects[ref(key)] = dict(isa=isa, **fields)
    return ref(key)


def file(path, kind):
    return add(path, 'PBXFileReference', lastKnownFileType=kind, path=path, sourceTree='<group>')


def build_file(item):
    return add(item + ' build', 'PBXBuildFile', fileRef=item)


sources = sorted({p.name for p in (root / 'Sources').glob('*.swift')} | {'GuestSession.swift', 'LinuxLabApp.swift', 'Fixture.swift'})
files = [file('Sources/' + name, 'sourcecode.swift') for name in sources]
header = file('Sources/ck_ish.h', 'sourcecode.c.h')
plist = file('Sources/Info.plist', 'text.plist.xml')
guest = file('Artifacts/guest', 'folder')
product = add('product', 'PBXFileReference', explicitFileType='wrapper.application',
              path='LinuxLab.app', sourceTree='BUILT_PRODUCTS_DIR', includeInIndex=0)
products = add('products', 'PBXGroup', children=[product], name='Products', sourceTree='<group>')
add('root', 'PBXGroup', children=files + [header, plist, guest, products], sourceTree='<group>')
package = add('local package', 'XCLocalSwiftPackageReference', relativePath='../..')
dependencies = [add(name + ' product', 'XCSwiftPackageProductDependency', productName=name)
                for name in ['ClaudeKit', 'ClaudeKitHarness']]
phases = []
for kind, items in [('Sources', files), ('Frameworks', []), ('Resources', [guest])]:
    phases.append(add(kind, 'PBX' + kind + 'BuildPhase', buildActionMask=2147483647,
                      files=[build_file(i) for i in items], runOnlyForDeploymentPostprocessing=0))

objects[ref('Frameworks')]['files'] = [
    add(item + ' build', 'PBXBuildFile', productRef=item) for item in dependencies
]
# SwiftPM embeds and signs NodeMobile when the local package supplies the binary target.
phases.append(add('embed', 'PBXCopyFilesBuildPhase', buildActionMask=2147483647,
                  dstPath='', dstSubfolderSpec=10, files=[], name='Embed Frameworks',
                  runOnlyForDeploymentPostprocessing=0))

base = dict(CLANG_ENABLE_MODULES='YES', SDKROOT='iphoneos', IPHONEOS_DEPLOYMENT_TARGET='18.0',
            SWIFT_VERSION='5.0', ARCHS='arm64', ENABLE_USER_SCRIPT_SANDBOXING='YES')
target = dict(PRODUCT_NAME='$(TARGET_NAME)', PRODUCT_BUNDLE_IDENTIFIER='ai.claudekit.linuxlab',
              DEVELOPMENT_TEAM='T9G4574SJG', CODE_SIGN_STYLE='Automatic', INFOPLIST_FILE='Sources/Info.plist',
              TARGETED_DEVICE_FAMILY='1', SUPPORTED_PLATFORMS='iphoneos', SUPPORTS_MACCATALYST='NO',
              SWIFT_OBJC_BRIDGING_HEADER='Sources/ck_ish.h', MARKETING_VERSION='0.1.0',
              CURRENT_PROJECT_VERSION='1', ENABLE_DEBUG_DYLIB='NO',
              LD_RUNPATH_SEARCH_PATHS=['$(inherited)', '@executable_path/Frameworks'],
              OTHER_LDFLAGS=['$(inherited)', '$(SRCROOT)/Artifacts/libCKIsh.a', '-lsqlite3', '-lresolv'])
for owner, settings in [('project', base), ('target', target)]:
    configs = []
    for name in ['Debug', 'Release']:
        current = dict(settings)
        if owner == 'project':
            current.update(SWIFT_OPTIMIZATION_LEVEL='-Onone' if name == 'Debug' else '-O',
                           DEBUG_INFORMATION_FORMAT='dwarf' if name == 'Debug' else 'dwarf-with-dsym')
        configs.append(add(owner + name, 'XCBuildConfiguration', buildSettings=current, name=name))
    add(owner + ' configs', 'XCConfigurationList', buildConfigurations=configs,
        defaultConfigurationIsVisible=0, defaultConfigurationName='Debug')
add('target', 'PBXNativeTarget', buildConfigurationList=ref('target configs'), buildPhases=phases,
    buildRules=[], dependencies=[], packageProductDependencies=dependencies, name='LinuxLab', productName='LinuxLab',
    productReference=product, productType='com.apple.product-type.application')
add('project', 'PBXProject', attributes={'LastUpgradeCheck': '2700'}, buildConfigurationList=ref('project configs'),
    compatibilityVersion='Xcode 14.0', developmentRegion='en', hasScannedForEncodings=0, knownRegions=['en', 'Base'],
    mainGroup=ref('root'), productRefGroup=products, projectDirPath='', projectRoot='', targets=[ref('target')],
    packageReferences=[package])


def encode(value, depth=0):
    indent = '\t' * depth
    if isinstance(value, dict):
        return '{\n' + ''.join(f'{indent}\t{json.dumps(k)} = {encode(v, depth + 1)};\n'
                                for k, v in value.items()) + indent + '}'
    if isinstance(value, list):
        return '(' + ', '.join(encode(v, depth) for v in value) + ')'
    return json.dumps(value)


data = dict(archiveVersion=1, classes={}, objectVersion=56, objects=objects, rootObject=ref('project'))
(project / 'project.pbxproj').write_text('// !$*UTF8*$!\n' + encode(data) + '\n')
build_ref = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ref("target")}" BuildableName="LinuxLab.app" BlueprintName="LinuxLab" ReferencedContainer="container:LinuxLab.xcodeproj"/>'
(schemes / 'LinuxLab.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{build_ref}</BuildActionEntry></BuildActionEntries></BuildAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{build_ref}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{build_ref}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
print(project)
