# ios/add_share_extension.rb — يضيف امتداد المشاركة «KM2» أثناء البناء
require 'xcodeproj'
require 'fileutils'

Dir.chdir(__dir__)

# تسجيل الرابط km2music:// في Info.plist للتطبيق
info_path = File.expand_path('Runner/Info.plist')
info = Xcodeproj::Plist.read_from_path(info_path)
types = (info['CFBundleURLTypes'] ||= [])
unless types.any? { |t| Array(t['CFBundleURLSchemes']).include?('km2music') }
  types << { 'CFBundleURLSchemes' => ['km2music'] }
end
info['FlutterDeepLinkingEnabled'] = false
Xcodeproj::Plist.write_to_path(info, info_path)
puts 'URL scheme km2music registered'
project = Xcodeproj::Project.open('Runner.xcodeproj')
if project.targets.any? { |t| t.name == 'Share' }
  puts 'Share extension already exists'
  exit 0
end

runner = project.targets.find { |t| t.name == 'Runner' }
bundle = runner.build_configurations
               .map { |c| c.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] }
               .compact.first
abort 'Runner bundle id not found' unless bundle

FileUtils.mkdir_p('Share')

File.write('Share/ShareViewController.swift', <<~'SWIFT')
  import UIKit

  class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
      let providers = items.flatMap { $0.attachments ?? [] }
      let preferred = providers.first { $0.hasItemConformingToTypeIdentifier("public.url") }
      let type = preferred != nil ? "public.url" : "public.plain-text"
      guard let provider = preferred ?? providers.first(where: {
        $0.hasItemConformingToTypeIdentifier(type)
      }) else { return done() }

      provider.loadItem(forTypeIdentifier: type, options: nil) { value, _ in
        let text = (value as? URL)?.absoluteString ?? (value as? String) ?? ""
        DispatchQueue.main.async { self.send(text) }
      }
    }

    private func send(_ text: String) {
      let found = text.range(of: "https?://\\S+", options: .regularExpression)
      var allowed = CharacterSet.alphanumerics
      allowed.insert(charactersIn: "-._~")
      if let range = found,
         let link = String(text[range]).addingPercentEncoding(withAllowedCharacters: allowed),
         let url = URL(string: "km2music://add?url=" + link) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self.next
        while let current = responder {
          if let appClass = NSClassFromString("UIApplication"), current.isKind(of: appClass),
             current.responds(to: selector), let imp = current.method(for: selector) {
            typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
            unsafeBitCast(imp, to: Open.self)(current, selector, url as NSURL, NSDictionary(), nil)
            break
          }
          responder = current.next
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.done() }
    }

    private func done() {
      extensionContext?.completeRequest(returningItems: nil)
    }
  }
SWIFT

File.write('Share/Info.plist', <<~PLIST)
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
  <plist version="1.0">
  <dict>
    <key>CFBundleDisplayName</key><string>KM2</string>
    <key>CFBundleName</key><string>$(PRODUCT_NAME)</string>
    <key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string>
    <key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>NSExtension</key>
    <dict>
      <key>NSExtensionPointIdentifier</key><string>com.apple.share-services</string>
      <key>NSExtensionPrincipalClass</key><string>$(PRODUCT_MODULE_NAME).ShareViewController</string>
      <key>NSExtensionAttributes</key>
      <dict>
        <key>NSExtensionActivationRule</key>
        <dict>
          <key>NSExtensionActivationSupportsWebURLWithMaxCount</key><integer>1</integer>
          <key>NSExtensionActivationSupportsText</key><true/>
        </dict>
      </dict>
    </dict>
  </dict>
  </plist>
PLIST

target = project.new_target(:app_extension, 'Share', :ios, '15.0')
group = project.main_group.new_group('Share', 'Share')
target.add_file_references([group.new_file('ShareViewController.swift')])
target.build_configurations.each do |c|
  c.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => "#{bundle}.Share",
    'PRODUCT_NAME' => 'Share',
    'INFOPLIST_FILE' => 'Share/Info.plist',
    'SWIFT_VERSION' => '5.0',
    'TARGETED_DEVICE_FAMILY' => '1,2',
    'IPHONEOS_DEPLOYMENT_TARGET' => '15.0',
    'APPLICATION_EXTENSION_API_ONLY' => 'YES',
    'SKIP_INSTALL' => 'YES'
  )
end

runner.add_dependency(target)
embed = runner.new_copy_files_build_phase('Embed App Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
file = embed.add_file_reference(target.product_reference)
file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

# قبل Thin Binary وإلا ظهر خطأ Cycle inside Runner
thin = runner.build_phases.index { |p| p.display_name == 'Thin Binary' }
runner.build_phases.move(embed, thin) if thin

project.save
puts "Share extension added: #{bundle}.Share"