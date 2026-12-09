#!/usr/bin/env ruby
require 'yaml'
require 'json'
require 'digest'
require 'pathname'
require 'open3'

usage = 'Usage: ruby Scripts/verify-local-pods.rb --after|--install-input|--retire-input [--corresponding-source]'
mode = ARGV[0]
corresponding_source = ARGV[1] == '--corresponding-source'
abort usage unless %w[--after --install-input --retire-input].include?(mode) &&
  (ARGV.size == 1 || (ARGV.size == 2 && corresponding_source && mode != '--retire-input'))
root = Pathname.new(File.expand_path('..', __dir__))
vendor = root.join('Vendor/Pods')
inv = JSON.parse(vendor.join('inventory.json').read)
baseline_path = vendor.join('original-Podfile.lock')
base = YAML.safe_load(baseline_path.read, permitted_classes: [Symbol])
current_path = root.join('Podfile.lock')
current = YAML.safe_load(current_path.read, permitted_classes: [Symbol])
fail_check = ->(message) { abort "LOCAL_PODS=FAIL;#{message}" }
expected = inv.fetch('pods').keys.to_h { |name| [name, "Vendor/Pods/#{name}"] }
expected.merge!('MGJRouter' => 'Vendor/MGJRouter', 'RegexKitLite' => 'Vendor/RegexKitLite')
fail_check.call('ROOT_COUNT') unless expected.size == 30
retired = inv.fetch('retired_pods')
fail_check.call('RETIREMENT_SCOPE') unless retired == ['KSCrash', 'MMKV', 'oc-util', 'ui-util'] && retired.all? { |name| expected.key?(name) }
active = expected.reject { |name, _| retired.include?(name) }
pre_retirement = mode == '--retire-input'
expected = pre_retirement ? expected.reject { |name, _| (retired - ['ui-util']).include?(name) } : active
fail_check.call('PODFILE_CHANGED') unless Digest::SHA1.file(root.join('Podfile')).hexdigest == inv.fetch('localized_podfile_sha1')
# Export mode excludes the retired source trees, not their lock/inventory metadata.
# Never infer the mode from missing files: a damaged development checkout must fail.
if corresponding_source
  retired.each do |name|
    dir = vendor.join(name)
    fail_check.call("RETIRED_SOURCE_PRESENT=#{name}") if dir.exist? || dir.symlink?
  end
end
inv.fetch('pods').each do |name, entry|
  next if corresponding_source && retired.include?(name)
  dir = vendor.join(name)
  fail_check.call("NOT_DIRECTORY=#{name}") unless dir.directory? && !dir.symlink?
  files = entry.fetch('files')
  actual = Dir.glob('**/*', File::FNM_DOTMATCH, base: dir.to_s).reject { |p| p.split('/').any? { |x| %w[. .. .DS_Store].include?(x) } }
  fail_check.call("SYMLINK=#{name}") if actual.any? { |p| dir.join(p).symlink? }
  actual = actual.select { |p| dir.join(p).file? }.sort
  fail_check.call("FILE_SET=#{name}") unless actual == files.keys.sort
  files.each do |relative, sha|
    fail_check.call("FILE_HASH=#{name}/#{relative}") unless Digest::SHA256.file(dir.join(relative)).hexdigest == sha
  end
  spec = dir.join("#{name}.podspec.json")
  fail_check.call("SPEC_HASH=#{name}") unless Digest::SHA1.file(spec).hexdigest == base.fetch('SPEC CHECKSUMS').fetch(name)
  data = JSON.parse(spec.read)
  fail_check.call("SPEC_IDENTITY=#{name}") unless data.fetch('name') == name && data.fetch('version').to_s == entry.fetch('version').to_s
end
expected.each do |name, path|
  dir = root.join(path)
  fail_check.call("LOCAL_SPEC_MISSING=#{name}") unless dir.directory? && dir.children.any? { |p| p.file? && ["#{name}.podspec", "#{name}.podspec.json"].include?(p.basename.to_s) }
end
if corresponding_source
  puts "VENDOR_INTEGRITY=PASS;MODE=CORRESPONDING_SOURCE;REMOTE_SNAPSHOT_COUNT=24;ACTIVE_ROOT_COUNT=#{active.size};RETIRED_SOURCE=ABSENT;HISTORICAL_LOCK_ROOT_COUNT=30"
else
  puts "VENDOR_INTEGRITY=PASS;REMOTE_SNAPSHOT_COUNT=28;ARCHIVED_ROOT_COUNT=30;ACTIVE_ROOT_COUNT=#{active.size}"
end
# Normalize order only. Preserve all node names, versions and dependency constraints.
normalize = lambda do |pods|
  pods.map do |item|
    if item.is_a?(Hash)
      fail_check.call('INVALID_PODS_ENTRY') unless item.size == 1
      name, deps = item.first
      [name, deps.sort]
    else
      [item, []]
    end
  end.sort_by(&:first)
end
base_graph = normalize.call(base.fetch('PODS'))
root_name = ->(entry) { entry.split(/[\s\/]/, 2).first }
remaining_graph = base_graph.reject { |name, _| retired.include?(root_name.call(name)) }
fail_check.call('RETIRED_POD_REQUIRED') if remaining_graph.any? { |_, deps| deps.any? { |dep| retired.include?(root_name.call(dep)) } }
expected_graph = pre_retirement ? base_graph.reject { |name, _| (retired - ['ui-util']).include?(root_name.call(name)) } : remaining_graph
fail_check.call('DEPENDENCY_GRAPH_CHANGED') unless normalize.call(current.fetch('PODS')) == expected_graph
# Development Pods may be serialized by CocoaPods before hashing. Verify
# both the preserved original bytes (above) and the exact CLI serialization.
original_checksums = base.fetch('SPEC CHECKSUMS').select { |name, _| expected.key?(name) }
local_checksums = current.fetch('SPEC CHECKSUMS')
fail_check.call('SPEC_CHECKSUM_SET') unless local_checksums.keys.sort == original_checksums.keys.sort && local_checksums.keys.sort == expected.keys.sort
changed = original_checksums.keys.select { |name| original_checksums.fetch(name) != local_checksums.fetch(name) }.sort
fail_check.call('COCOAPODS_VERSION_CHANGED') unless current.fetch('COCOAPODS') == base.fetch('COCOAPODS')
unless changed.empty?
  begin
    version, _, status = Open3.capture3('pod', '--version')
    fail_check.call('COCOAPODS_CLI_VERSION') unless status.success? && version.strip == base.fetch('COCOAPODS')
    changed.each do |name|
      fail_check.call("UNEXPECTED_LOCAL_SPEC_CHANGE=#{name}") unless inv.fetch('pods').key?(name)
      spec = vendor.join(name, "#{name}.podspec.json")
      generated, _, status = Open3.capture3('pod', 'ipc', 'spec', spec.to_s, '--no-ansi')
      fail_check.call("SPEC_SERIALIZATION_FAILED=#{name}") unless status.success?
      begin
        fail_check.call("SPEC_SEMANTIC_CHANGED=#{name}") unless JSON.parse(generated) == JSON.parse(spec.binread)
      rescue JSON::ParserError
        fail_check.call("SPEC_SERIALIZATION_INVALID=#{name}")
      end
      fail_check.call("SPEC_SERIALIZATION_HASH=#{name}") unless Digest::SHA1.hexdigest(generated) == local_checksums.fetch(name)
      puts "SPEC_SERIALIZATION=#{name};SEMANTIC_EQUAL=YES;LOCK_SHA1_MATCH=YES"
    end
  rescue Errno::ENOENT
    fail_check.call('COCOAPODS_CLI_MISSING')
  end
end
puts "SPEC_CHECKSUMS=VERIFIED;UNCHANGED=#{expected.size - changed.size};SERIALIZATION_VERIFIED=#{changed.size}"
fail_check.call('REMOTE_SPEC_REPOS_PRESENT') unless (current['SPEC REPOS'] || {}).empty?
external = current.fetch('EXTERNAL SOURCES')
fail_check.call('EXTERNAL_SOURCE_SET') unless external.keys.sort == expected.keys.sort
expected.each do |name, path|
  fail_check.call("NONLOCAL_SOURCE=#{name}") unless external.fetch(name).transform_keys { |key| key.to_s.delete_prefix(':') } == { 'path' => path }
end
expected_dependencies = expected.map { |name, path| "#{name} (from `#{path}`)" }.sort
fail_check.call('DIRECT_DEPENDENCIES_CHANGED') unless current.fetch('DEPENDENCIES').sort == expected_dependencies
expected_podfile_checksum = pre_retirement ? inv.fetch('pre_ui_util_retirement_podfile_sha1') : inv.fetch('localized_podfile_sha1')
fail_check.call('PODFILE_CHECKSUM_MISMATCH') unless current.fetch('PODFILE CHECKSUM') == expected_podfile_checksum
if %w[--install-input --retire-input].include?(mode)
  puts 'LOCAL_PODS_INSTALL_INPUT=PASS'
  exit
end
fail_check.call('MANIFEST_LOCK_MISMATCH') unless root.join('Pods/Manifest.lock').binread == current_path.binread
# Validate the generated integration as well as its lock. No KSCrash target or link settings may remain.
project = root.join('Pods/Pods.xcodeproj/project.pbxproj')
fail_check.call('PODS_PROJECT_MISSING') unless project.file?
fail_check.call('RETIRED_POD_IN_PROJECT') if retired.any? { |name| [name, name.tr('-', '_')].any? { |spelling| project.read.include?(spelling) } }
Dir.glob('Pods-rework-reader*/**/*.{xcconfig,sh,xcfilelist}', base: root.join('Pods/Target Support Files').to_s).each do |path|
  fail_check.call('RETIRED_POD_IN_SUPPORT_FILES') if retired.any? { |name| [name, name.tr('-', '_')].any? { |spelling| root.join('Pods/Target Support Files', path).read.include?(spelling) } }
end
puts "DEPENDENCY_GRAPH=ONLY_KSCRASH_MMKV_OC_UTIL_UI_UTIL_REMOVED;SPEC_CHECKSUMS=VERIFIED;LOCAL_PATHS=#{active.size}/#{active.size};PODS_LOCK=PASS"
puts 'RETIRED_PODS_GENERATED_INTEGRATION=ABSENT'
puts 'LOCAL_PODS_POSTINSTALL=PASS'
