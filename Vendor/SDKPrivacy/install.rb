require 'pathname'

module PageswellSDKPrivacy
  VERSIONS = {
    'IQKeyboardManager' => '6.5.5',
    'MBProgressHUD' => '1.2.0',
    'SDWebImage' => '4.4.8',
    'SVProgressHUD' => '2.2.5',
    'ChameleonFramework' => '2.1.0',
    'ReactiveObjC' => '3.1.1',
    'ui-base' => '0.1.5'
  }.freeze

  def self.install(installer)
    project = installer.pods_project
    plans = VERSIONS.map do |name, version|
      pods = installer.pod_targets.select { |pod| pod.root_spec.name == name }
      unless pods.size == 1 && pods.first.root_spec.version.to_s == version
        raise "SDK privacy: #{name} version/target changed; re-audit required"
      end
      targets = project.targets.select { |target| target.name == name }
      raise "SDK privacy: expected one framework target for #{name}" unless targets.size == 1 && targets.first.product_type == 'com.apple.product-type.framework'
      path = Pathname.new(File.join(__dir__, name, 'PrivacyInfo.xcprivacy')).realpath
      target = targets.first
      phase = target.resources_build_phase
      existing = phase.files_references.select { |ref| File.basename(ref.path.to_s) == 'PrivacyInfo.xcprivacy' }
      unless existing.empty? || (existing.size == 1 && existing.first.real_path.realpath == path)
        raise "SDK privacy: conflicting manifest in #{name}; re-audit required"
      end
      [name, phase, path, existing]
    end
    plans.each do |name, phase, path, existing|
      if existing.empty?
        relative = path.relative_path_from(project.main_group.real_path.realpath)
        ref = project.main_group.new_file(relative.to_s)
        phase.add_file_reference(ref, true)
      end
      puts "SDK_PRIVACY_RESOURCE=#{name};VERSION=#{VERSIONS.fetch(name)};PRESENT"
    end
  end
end
