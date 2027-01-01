# The CloudStream engine's place on iPhone and iPad: a Java machine inside the app (an iPhone starts no
# other program), OpenJDK's Zero, which translates nothing to machine code. It is built by
# native/cloudstream/tool/ios (build_openjdk.sh device, package_openjdk.sh) into Frameworks. A build without
# it has an empty plugin here and says it can't run extensions; the app is no bigger for it.
Pod::Spec.new do |s|
  s.name             = 'vyse_cloudstream'
  s.version          = '1.0.0'
  s.summary          = 'Runs the CloudStream engine in a Java machine inside the app, when one is built in.'
  s.homepage         = 'https://vysetv.cc'
  s.license          = { :type => 'GPL-3.0' }
  s.author           = 'VyseTV'
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.ios.deployment_target = '15.5'
  config = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386 x86_64' }
  if File.directory?(File.join(__dir__, 'Frameworks', 'OpenJDKRuntime.xcframework'))
    s.vendored_frameworks = 'Frameworks/OpenJDKRuntime.xcframework'
    s.frameworks = 'OpenJDKRuntime'
    config['GCC_PREPROCESSOR_DEFINITIONS'] = '$(inherited) VYSE_CLOUDSTREAM_VM=1'
  else
    config['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'i386'
  end
  s.pod_target_xcconfig = config
end
