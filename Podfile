# Uncomment the next line to define a global platform for your project
platform :ios, '18.0'

# CocoaPods 1.16.2 otherwise initializes the default remote Specs CDN.
# The installer supplies a temporary, project-derived local Git index.
local_specs_url = ENV.fetch('PAGESWELL_LOCAL_SPECS_URL') do
  raise 'Install dependencies with python3 Scripts/install-local-pods.py'
end
raise 'Pageswell Specs source must be a local file URL' unless local_specs_url.start_with?('file:///')
source local_specs_url
inhibit_all_warnings! 

target 'rework-reader' do
  # Uncomment the next line if you're using Swift or would like to use dynamic frameworks
  use_frameworks!
  pod 'oc-base', :path => 'Vendor/Pods/oc-base'
  pod 'oc-string', :path => 'Vendor/Pods/oc-string'
  pod 'oc-date', :path => 'Vendor/Pods/oc-date'
#  pod 'oc-net', :podspec => '../../base/oc-net/oc-net.podspec'
  pod 'ui-base', :path => 'Vendor/Pods/ui-base'
  pod 'mvc-base', :path => 'Vendor/Pods/mvc-base'
  pod 'MGJRouter', :path => 'Vendor/MGJRouter'
  pod 'RegexKitLite', :path => 'Vendor/RegexKitLite'
#  pod 'mvc-middleware', :podspec => '../../mvc/mvc-middleware/mvc-middleware.podspec'

  #多线程
  pod 'coobjc', :path => 'Vendor/Pods/coobjc'

  #RSS解析库
#  pod 'Fork-MWFeedParser'
  
  #log框架
#  pod 'CocoaLumberjack'
  
  #相对时间转换工具
  pod 'DateTools', :path => 'Vendor/Pods/DateTools'
  
  #图片浏览器
  pod 'Fork-MWPhotoBrowser', :path => 'Vendor/Pods/Fork-MWPhotoBrowser'
  
  #img
  pod 'SDWebImage', :path => 'Vendor/Pods/SDWebImage'
  
  #xml解析
  pod 'KissXML', :path => 'Vendor/Pods/KissXML'
  
  #iCloud同步
#  pod 'Ensembles'

  # 网页长图生成
  pod 'TYSnapshotScroll', :path => 'Vendor/Pods/TYSnapshotScroll'
  
  pod 'PromiseKit', :path => 'Vendor/Pods/PromiseKit'
 
  pod 'Masonry', :path => 'Vendor/Pods/Masonry'
  
  # Pin transitive roots to the same local snapshots.
  pod 'ChameleonFramework', :path => 'Vendor/Pods/ChameleonFramework'
  pod 'Classy', :path => 'Vendor/Pods/Classy'
  pod 'DACircularProgress', :path => 'Vendor/Pods/DACircularProgress'
  pod 'DZNEmptyDataSet', :path => 'Vendor/Pods/DZNEmptyDataSet'
  pod 'IQKeyboardManager', :path => 'Vendor/Pods/IQKeyboardManager'
  pod 'MBProgressHUD', :path => 'Vendor/Pods/MBProgressHUD'
  pod 'MagicalRecord', :path => 'Vendor/Pods/MagicalRecord'
  pod 'ReactiveObjC', :path => 'Vendor/Pods/ReactiveObjC'
  pod 'SVProgressHUD', :path => 'Vendor/Pods/SVProgressHUD'
  pod 'cocore', :path => 'Vendor/Pods/cocore'
  pod 'pop', :path => 'Vendor/Pods/pop'

  # Pods for rework-reader
  target 'rework-readerTests' do
    inherit! :search_paths
    # Pods for testing
  end

end

require_relative 'Vendor/SDKPrivacy/install'

post_install do |installer|
  PageswellSDKPrivacy.install(installer)
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |configuration|
      configuration.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
    end
  end
end
