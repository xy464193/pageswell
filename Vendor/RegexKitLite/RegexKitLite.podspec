Pod::Spec.new do |s|
  s.name = 'RegexKitLite'
  s.version = '4.0'
  s.summary = 'A small regular expression library for Objective-C.'
  s.homepage = 'https://regexkit.sourceforge.net/RegexKitLite/'
  s.license = 'BSD'
  s.author = 'John Engelhart'
  s.platform = :ios, '6.0'
  s.source = { :http => 'https://downloads.sourceforge.net/regexkit/RegexKitLite-4.0.tar.bz2' }
  s.source_files = 'RegexKitLite.{h,m}'
  s.libraries = 'icucore'
  s.requires_arc = false
end
