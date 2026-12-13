import 'package:flutter/material.dart';

/// English ('en') and Tamil ('ta') localizations for Smart Mark Scan.
class AppLocalizations {
  final Locale locale;

  const AppLocalizations(this.locale);

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        const AppLocalizations(Locale('en'));
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static const supportedLocales = [Locale('en'), Locale('ta')];

  bool get isTamil => locale.languageCode == 'ta';

  String t(String key) {
    final map = isTamil ? _ta : _en;
    return map[key] ?? _en[key] ?? key;
  }

  static const Map<String, String> _en = {
    'app_name': 'Smart Mark Scan',
    'tagline': 'Scan booklets & mark sheets straight into Excel — 100% offline.',
    'nav_home': 'Home',
    'nav_scan': 'Scan',
    'nav_files': 'Files',
    'nav_profile': 'Profile',
    'choose_language': 'Choose Language',
    'skip': 'Skip',
    'next': 'Next',
    'get_started': 'Get Started',
    'slide1_title': 'Point, Select & Scan',
    'slide1_desc': 'Auto-detect answer booklets and tables, crop proof images, and read marks offline.',
    'slide2_title': 'Zero Manual Typing',
    'slide2_desc': 'Digits match the exact student row and Excel column with red low-confidence highlights.',
    'slide3_title': 'Auto Capture to Excel',
    'slide3_desc': 'Dual-entry checks, audit trails, encrypted proofs, and instant Excel auto-save.',
    'login_title': 'Select Your Role',
    'login_subtitle': 'Role-based offline access with fingerprint & PIN lock',
    'role_staff': 'Staff',
    'role_hod': 'HOD',
    'role_exam_cell': 'Exam Cell',
    'enter_name': 'Full Name',
    'enter_dept': 'Department',
    'enter_pin': '4-Digit PIN (default 1234)',
    'unlock_biometric': 'Unlock with Fingerprint',
    'sign_in': 'Continue',
    'greeting': 'Welcome back,',
    'start_scan': 'Start Scan',
    'start_scan_sub': 'Open camera & scan booklets into Excel in seconds',
    'quick_actions': 'Quick Scan Modes',
    'mode_booklet': 'Booklet',
    'mode_table': 'Table',
    'mode_single': 'Single Value',
    'recent_sessions': 'Recent Sessions',
    'pending_booklets': 'Pending Booklets',
    'setup_scan': 'Scan Setup',
    'pick_excel': 'Pick Excel File (.xlsx)',
    'choose_excel_source': 'Choose Excel Source',
    'excel_source_prompt': 'Is this a Normal Local Excel (.xlsx) or a Google Account Excel?',
    'normal_excel': 'Normal Local Excel (.xlsx)',
    'normal_excel_sub': 'Pick an .xlsx file saved on your phone',
    'google_excel': 'Google Account Excel',
    'google_excel_sub': 'Connect Google account & Google Sheet link',
    'create_sample_excel': 'Use Sample College Sheet',
    'select_subject': 'Subject',
    'select_exam': 'Exam',
    'select_column': 'Target Excel Column',
    'value_type': 'Column Value Type',
    'saved_templates': 'Load Saved Template',
    'save_as_template': 'Save Current Setup as Template',
    'launch_scanner': 'Open Camera Scanner',
    'dark_hall': 'Dark Hall',
    'flash': 'Flash',
    'auto_capture': 'Auto',
    'capture': 'Capture',
    'demo_sample': 'Test Sample',
    'confirm': 'Confirm & Save',
    'edit': 'Edit',
    'retake': 'Retake',
    'voice_confirm': 'Voice',
    'absent': 'AB',
    'malpractice': 'Malpractice',
    'withheld': 'Withheld',
    'low_conf_warning': 'Red digits have low confidence — please verify.',
    'files_title': 'Files & Proof Search',
    'search_hint': 'Search name or register no (e.g. 24CS001)...',
    'filter_options': 'Filter & Sort',
    'reset': 'Reset',
    'apply_filters': 'Apply Filters',
    'clear_all': 'Clear All',
    'all': 'All',
    'needs_review': 'Needs Review',
    'low_confidence': 'Low Confidence',
    'mismatches': 'Mismatches',
    'verified': 'Verified',
    'reports_title': 'Analytics & Reports',
    'export_pdf': 'Official PDF',
    'notify_hod': 'Notify HOD',
    'export_csv': 'Export CSV',
    'export_excel': 'Share Excel',
    'profile_title': 'Profile & Settings',
    'language': 'Language',
    'theme': 'Theme',
    'cloud_backup': 'Cloud Backup & Sync',
    'security_lock': 'Security & AES-256 Lock',
    'audit_history': 'Edit Audit History',
    'grace_rules': 'Grace & Moderation Rules',
    'logout': 'Switch Role / Logout',
    'biometric_lock': 'Fingerprint / Face App Lock',
    'biometric_reason': 'Verify your fingerprint or face to access college marks',
    'app_locked': 'Smart Mark Scan Locked',
    'use_pin_instead': 'Use 4-Digit PIN Instead',
    'unlock_with_pin': 'Unlock with PIN',
    'appearance': 'Appearance & Theme',
    'theme_color': 'App Theme Color',
    'scanner_ocr_prefs': 'Scanner & OCR Preferences',
    'role_permissions': 'Role & Access Permissions',
  };

  static const Map<String, String> _ta = {
    'app_name': 'ஸ்மார்ட் மார்க் ஸ்கேன்',
    'tagline': 'விடைத்தாள் & மதிப்பெண் பட்டியலை எக்ஸெலில் நேரடியாக சேமிக்கவும்.',
    'nav_home': 'முகப்பு',
    'nav_scan': 'ஸ்கேன்',
    'nav_files': 'கோப்புகள்',
    'nav_profile': 'அமைப்பு',
    'choose_language': 'மொழியைத் தேர்ந்தெடுக்கவும்',
    'skip': 'தவிர்',
    'next': 'அடுத்து',
    'get_started': 'தொடங்கவும்',
    'slide1_title': 'தேர்ந்தெடுத்து ஸ்கேன் செய்யவும்',
    'slide1_desc': 'விடைத்தாள் மற்றும் அட்டவணைகளை தானாக கண்டறிந்து மதிப்பெண்களைப் படிக்கிறது.',
    'slide2_title': 'தட்டச்சு தேவையில்லை',
    'slide2_desc': 'மாணவர் பதிவு எண்ணுக்கு ஏற்ப சரியான எக்ஸெல் கட்டத்தில் மதிப்பெண் சேமிக்கப்படும்.',
    'slide3_title': 'தானியங்கி எக்ஸெல் பதிவு',
    'slide3_desc': 'இருவர் சரிபார்ப்பு, திருத்த வரலாறு மற்றும் உடனடி எக்ஸெல் சேமிப்பு.',
    'login_title': 'பதவியைத் தேர்ந்தெடுக்கவும்',
    'login_subtitle': 'கைரேகை மற்றும் PIN பாதுகாப்புடன் ஆஃப்லைன் உள்நுழைவு',
    'role_staff': 'ஆசிரியர்',
    'role_hod': 'துறைத் தலைவர்',
    'role_exam_cell': 'தேர்வுப் பிரிவு',
    'enter_name': 'முழுப் பெயர்',
    'enter_dept': 'துறை',
    'enter_pin': '4-இலக்க PIN (1234)',
    'unlock_biometric': 'கைரேகையால் திறக்கவும்',
    'sign_in': 'தொடரவும்',
    'greeting': 'வணக்கம்,',
    'start_scan': 'ஸ்கேன் தொடங்கவும்',
    'start_scan_sub': 'விடைத்தாள்களை நொடிகளில் எக்ஸெலில் பதிவு செய்யவும்',
    'quick_actions': 'விரைவு ஸ்கேன் வகைகள்',
    'mode_booklet': 'விடைத்தாள்',
    'mode_table': 'அட்டவணை',
    'mode_single': 'ஒற்றை மதிப்பு',
    'recent_sessions': 'சமீபத்திய அமர்வுகள்',
    'pending_booklets': 'மீதமுள்ள தாள்கள்',
    'setup_scan': 'ஸ்கேன் அமைப்பு',
    'pick_excel': 'எக்ஸெல் கோப்பைத் தேர்வு செய் (.xlsx)',
    'choose_excel_source': 'எக்ஸெல் வகையைத் தேர்ந்தெடுக்கவும்',
    'excel_source_prompt': 'இது சாதாரண எக்ஸெல் கோப்பா அல்லது Google கணக்கு எக்ஸெலா?',
    'normal_excel': 'சாதாரண எக்ஸெல் (.xlsx)',
    'normal_excel_sub': 'தொலைபேசியில் உள்ள .xlsx கோப்பைத் தேர்வு செய்',
    'google_excel': 'Google கணக்கு எக்ஸெல் (Google Sheet)',
    'google_excel_sub': 'Google கணக்கு & Sheet இணைப்பை உள்ளிடவும்',
    'create_sample_excel': 'மாதிரி எக்ஸெல் கோப்பைப் பயன்படுத்து',
    'select_subject': 'பாடம்',
    'select_exam': 'தேர்வு',
    'select_column': 'எக்ஸெல் நெடுவரிசை',
    'value_type': 'மதிப்பு வகை',
    'saved_templates': 'சேமித்த டெம்ப்ளேட்',
    'save_as_template': 'டெம்ப்ளேட்டாக சேமி',
    'launch_scanner': 'கேமரா ஸ்கேனர் திற',
    'dark_hall': 'இருள் அறை',
    'flash': 'ஃபிளாஷ்',
    'auto_capture': 'தானியங்கி',
    'capture': 'படம் பிடி',
    'demo_sample': 'மாதிரி ஸ்கேன்',
    'confirm': 'உறுதி செய்து சேமி',
    'edit': 'திருத்து',
    'retake': 'மீண்டும் எடு',
    'voice_confirm': 'குரல்',
    'absent': 'இல்லை (AB)',
    'malpractice': 'முறைகேடு',
    'withheld': 'நிறுத்தம்',
    'low_conf_warning': 'சிவப்பு எண்களை சரிபார்க்கவும்.',
    'files_title': 'கோப்புகள் & தேடல்',
    'search_hint': 'பெயர் அல்லது பதிவு எண் தேடவும்...',
    'filter_options': 'வடிகட்டி & வரிசை',
    'reset': 'மீட்டமை',
    'apply_filters': 'பயன்படுத்து',
    'clear_all': 'அனைத்தும் நீக்கு',
    'all': 'அனைத்தும்',
    'needs_review': 'சரிபார்ப்பு தேவை',
    'low_confidence': 'குறைந்த நம்பகம்',
    'mismatches': 'வேறுபாடுகள்',
    'verified': 'சரிபார்க்கப்பட்டது',
    'reports_title': 'அறிக்கைகள் & பகுப்பாய்வு',
    'export_pdf': 'அதிகாரப்பூர்வ PDF',
    'notify_hod': 'HOD-க்கு அனுப்பு',
    'export_csv': 'CSV ஏற்றுமதி',
    'export_excel': 'எக்ஸெல் பகிர்வு',
    'profile_title': 'சுயவிவரம் & அமைப்புகள்',
    'language': 'மொழி',
    'theme': 'வண்ணத் தோற்றம்',
    'cloud_backup': 'கிளவுட் காப்பு & ஒத்திசைவு',
    'security_lock': 'AES-256 & பூட்டு பாதுகாப்பு',
    'audit_history': 'திருத்த வரலாறு',
    'grace_rules': 'கருணை மதிப்பெண் விதிகள்',
    'logout': 'வெளியேறு / பதவி மாற்று',
    'biometric_lock': 'கைரேகை / முகப் பூட்டு',
    'biometric_reason': 'மதிப்பெண்களைப் பார்க்க கைரேகை அல்லது முகத்தைச் சரிபார்க்கவும்',
    'app_locked': 'செயலி பூட்டப்பட்டுள்ளது',
    'use_pin_instead': 'PIN எண்ணைப் பயன்படுத்து',
    'unlock_with_pin': 'PIN மூலம் திறக்கவும்',
    'appearance': 'தோற்றம் & வண்ணம்',
    'theme_color': 'செயலி வண்ணத் தீம்',
    'scanner_ocr_prefs': 'ஸ்கேனர் & OCR விருப்பங்கள்',
    'role_permissions': 'பதவி & அனுமதி விவரங்கள்',
  };
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      AppLocalizations.supportedLocales
          .any((l) => l.languageCode == locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      AppLocalizations(locale);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}
