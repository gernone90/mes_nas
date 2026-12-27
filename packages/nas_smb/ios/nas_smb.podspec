#
# Utilisé seulement si Swift Package Manager est désactivé dans Flutter.
# Le chemin normal (et celui du workflow GitHub Actions) est SPM : voir
# nas_smb/Package.swift, qui récupère AMSMB2 depuis GitHub.
#
Pod::Spec.new do |s|
  s.name             = 'nas_smb'
  s.version          = '1.0.0'
  s.summary          = 'SMB 2/3 natif pour Mes NAS (AMSMB2).'
  s.description      = 'Accès SMB 2/3 via AMSMB2 derrière une interface Dart commune.'
  s.homepage         = 'https://github.com/amosavian/AMSMB2'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Mes NAS' => 'mesnas@localhost' }
  s.source           = { :path => '.' }
  s.source_files = 'nas_smb/Sources/nas_smb/**/*.swift'
  s.dependency 'Flutter'
  s.dependency 'AMSMB2'
  s.platform = :ios, '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
  s.resource_bundles = {'nas_smb_privacy' => ['nas_smb/Sources/nas_smb/PrivacyInfo.xcprivacy']}
end
