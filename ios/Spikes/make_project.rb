# Creates PirikuraSpikes.xcodeproj: the measurement app and its UI-test runner. Run from ios/Spikes on a Mac
# with the xcodeproj gem. Bundle IDs are separate from Pirikura, so it never replaces the TestFlight app.
require 'xcodeproj'

abort 'PirikuraSpikes.xcodeproj exists' if File.exist?('PirikuraSpikes.xcodeproj')
project = Xcodeproj::Project.new('PirikuraSpikes.xcodeproj', false, 77)

def synced_group(project, path)
  group = project.new(Xcodeproj::Project::Object::PBXFileSystemSynchronizedRootGroup)
  group.path = path
  group.source_tree = '<group>'
  project.main_group.children << group
  group
end

def common(settings)
  settings['CODE_SIGN_STYLE'] = 'Automatic'
  settings['DEVELOPMENT_TEAM'] = 'D47RTK2P5M'
  settings['SWIFT_VERSION'] = '5.0'
  settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  settings['TARGETED_DEVICE_FAMILY'] = '1,2'
  settings['GENERATE_INFOPLIST_FILE'] = 'YES'
  settings['MARKETING_VERSION'] = '1.0'
  settings['CURRENT_PROJECT_VERSION'] = '1'
end

app = project.new_target(:application, 'PirikuraSpikes', :ios, '17.0')
app.file_system_synchronized_groups << synced_group(project, 'PirikuraSpikes')
app.build_configurations.each do |config|
  s = config.build_settings
  common(s)
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.mediaglyphics.pirikura.spikes'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['INFOPLIST_KEY_NSCameraUsageDescription'] = 'Measures live cut-outs from the front camera. Nothing leaves the phone.'
  s['INFOPLIST_KEY_UILaunchScreen_Generation'] = 'YES'
  s['INFOPLIST_KEY_UISupportedInterfaceOrientations'] = 'UIInterfaceOrientationPortrait'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks']
  s['ENABLE_PREVIEWS'] = 'NO'
end

tests = project.new_target(:ui_test_bundle, 'PirikuraSpikesUITests', :ios, '17.0')
tests.file_system_synchronized_groups << synced_group(project, 'PirikuraSpikesUITests')
tests.add_dependency(app)
tests.build_configurations.each do |config|
  s = config.build_settings
  common(s)
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.mediaglyphics.pirikura.spikes.uitests'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['TEST_TARGET_NAME'] = 'PirikuraSpikes'
end

# Swift links Foundation itself; drop the SDK-pinned framework references new_target adds.
[app, tests].each do |target|
  target.frameworks_build_phase.files.dup.each do |build_file|
    ref = build_file.file_ref
    target.frameworks_build_phase.remove_build_file(build_file)
    ref.remove_from_project if ref && ref.referrers.empty?
  end
end
project.frameworks_group.remove_from_project if project.frameworks_group.children.empty?

project.save

# Write the shared scheme by hand: on mac-build, xcodeproj's XCScheme can't load (a rexml version conflict).
def ref(target)
  %(<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "#{target.uuid}" BuildableName = "#{target.product_reference.path}" BlueprintName = "#{target.name}" ReferencedContainer = "container:PirikuraSpikes.xcodeproj"></BuildableReference>)
end
dir = 'PirikuraSpikes.xcodeproj/xcshareddata/xcschemes'
require 'fileutils'
FileUtils.mkdir_p(dir)
File.write("#{dir}/PirikuraSpikes.xcscheme", <<~XML)
  <?xml version="1.0" encoding="UTF-8"?>
  <Scheme LastUpgradeVersion = "1600" version = "1.7">
     <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
        <BuildActionEntries>
           <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
              #{ref(app)}
           </BuildActionEntry>
        </BuildActionEntries>
     </BuildAction>
     <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
        <Testables>
           <TestableReference skipped = "NO">
              #{ref(tests)}
           </TestableReference>
        </Testables>
     </TestAction>
     <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
        <BuildableProductRunnable runnableDebuggingMode = "0">
           #{ref(app)}
        </BuildableProductRunnable>
     </LaunchAction>
  </Scheme>
XML
$stderr.puts 'created PirikuraSpikes.xcodeproj'
