import 'package:flutter/material.dart';

/// English ('en') and Tamil ('ta') localizations for Smart Excel Scan.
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
    'app_name': 'Smart Excel Scan',
    'tagline': 'Scan anything straight into Excel & Google Sheets — zero manual typing.',
    'nav_home': 'Home',
    'nav_scan': 'Scan',
    'nav_files': 'Sheets',
    'nav_profile': 'Settings',
    'choose_language': 'Choose Language',
    'skip': 'Skip',
    'next': 'Next',
    'get_started': 'Get Started',
    'slide1_title': 'Scan Any Document or Table',
    'slide1_desc': 'Point your camera at any table, bill, list, or form and extract every value in seconds.',
    'slide2_title': 'Pick Sheet & Columns in 1 Tap',
    'slide2_desc': 'Choose your Excel/Google Sheet, tab, and columns in a quick popup — or create a new sheet.',
    'slide3_title': 'Sync with Google Account',
    'slide3_desc': 'Sign in with Google to browse Drive sheets, auto-save scans live, and work offline anytime.',
    'login_title': 'Sign In to Smart Excel',
    'login_subtitle': 'Connect your Google Account to sync Drive & Google Sheets, or continue offline.',
    'enter_name': 'Your Name',
    'sign_in': 'Continue Offline',
    'greeting': 'Welcome,',
    'start_scan': 'Quick Scan to Sheet',
    'start_scan_sub': 'Scan any table, form, bill, or text and convert straight to Excel or Google Sheets',
    'quick_actions': 'Scan Modes',
    'mode_table': 'Table / Grid',
    'mode_document': 'Form / Text',
    'mode_single': 'Quick Cell',
    'recent_sessions': 'Recent Sheets & Scans',
    'setup_scan': 'Sheet & Scan Setup',
    'pick_excel': 'Destination Sheet',
    'choose_excel_source': 'Choose Sheet Source',
    'excel_source_prompt': 'Pick a local Excel (.xlsx / .csv), connect a Google Sheet, or create a new one.',
    'normal_excel': 'Local Excel / CSV',
    'normal_excel_sub': 'Pick an .xlsx or .csv file from your device',
    'google_excel': 'Google Account Sheet',
    'google_excel_sub': 'Browse Google Drive or paste a Google Sheet link',
    'create_sample_excel': 'Create New Sheet',
    'select_column': 'Target Excel Column',
    'value_type': 'Column Value Type',
    'saved_templates': 'Load Saved Template',
    'save_as_template': 'Save Current Setup as Template',
    'launch_scanner': 'Open Camera Scanner',
    'dark_hall': 'Low Light',
    'flash': 'Flash',
    'auto_capture': 'Auto',
    'capture': 'Scan',
    'demo_sample': 'Test Sample',
    'confirm': 'Convert & Save to Sheet',
    'edit': 'Edit',
    'retake': 'Retake',
    'voice_confirm': 'Voice',
    'low_conf_warning': 'Highlighted characters have lower OCR confidence — quick check recommended.',
    'files_title': 'Sheets & Scanned Entries',
    'search_hint': 'Search scanned entries or sheets...',
    'filter_options': 'Filter & Sort',
    'reset': 'Reset',
    'apply_filters': 'Apply Filters',
    'clear_all': 'Clear All',
    'all': 'All',
    'needs_review': 'Needs Review',
    'low_confidence': 'Low Confidence',
    'verified': 'Verified',
    'profile_title': 'Account & Settings',
    'language': 'Language',
    'theme': 'Theme',
    'cloud_backup': 'Google Account & Cloud Sync',
    'security_lock': 'Security & PIN Lock',
    'audit_history': 'Edit Audit History',
    'logout': 'Sign Out / Switch Account',
    'biometric_lock': 'Fingerprint / Face App Lock',
    'unlock_biometric': 'Unlock with Fingerprint',
    'biometric_reason': 'Verify your fingerprint or face to unlock Smart Excel Scan',
    'app_locked': 'Smart Excel Scan Locked',
    'use_pin_instead': 'Use 4-Digit PIN Instead',
    'enter_pin': 'Enter PIN',
    'unlock_with_pin': 'Unlock with PIN',
    'appearance': 'Appearance & Theme',
    'theme_color': 'App Theme Color',
    'scanner_ocr_prefs': 'Scanner & Quick Convert',
    'general_section': 'GENERAL',
    'scanner_section': 'SCANNER',
    'security_section': 'SECURITY & DATA',
    'large_text': 'Large Text',
    'quick_save': 'Quick Save',
    'quick_save_sub': 'Skip popup on repeat scans',
    'auto_scan': 'Auto Scan',
    'auto_scan_sub': 'Capture steady pages automatically',
    'enhance_image': 'Enhance Image',
    'enhance_image_sub': 'Fix low light & blur',
    'voice_readback': 'Voice Readback',
    'app_lock': 'App Lock',
    'change_pin': 'Change PIN',
    'saved_templates_title': 'Saved Templates',
    'advanced': 'Advanced',
    'advanced_sub': 'Cloud sync, access & audit log',
  };

  static const Map<String, String> _ta = {
    'app_name': 'ஸ்மார்ட் எக்ஸெல் ஸ்கேன்',
    'tagline': 'எந்தத் தாளையும் எக்ஸெல் & கூகுள் ஷீட்டாக உடனே மாற்றவும்.',
    'nav_home': 'முகப்பு',
    'nav_scan': 'ஸ்கேன்',
    'nav_files': 'ஷீட்கள்',
    'nav_profile': 'அமைப்பு',
    'choose_language': 'மொழியைத் தேர்ந்தெடுக்கவும்',
    'skip': 'தவிர்',
    'next': 'அடுத்து',
    'get_started': 'தொடங்கவும்',
    'slide1_title': 'எதையும் ஸ்கேன் செய்யவும்',
    'slide1_desc': 'அட்டவணை, பில், பட்டியல் அல்லது படிவங்களை நொடிகளில் ஸ்கேன் செய்யுங்கள்.',
    'slide2_title': 'ஷீட் & நெடுவரிசையைத் தேர்வு செய்',
    'slide2_desc': 'ஸ்கேன் செய்தவுடன் எக்ஸெல்/கூகுள் ஷீட் மற்றும் நெடுவரிசையைத் தேர்ந்தெடுத்து சேமிக்கவும்.',
    'slide3_title': 'கூகுள் கணக்குடன் ஒத்திசைவு',
    'slide3_desc': 'Google கணக்கில் உள்நுழைந்து Drive ஷீட்களில் நேரடியாக சேமிக்கவும்.',
    'login_title': 'ஸ்மார்ட் எக்ஸெல் உள்நுழைவு',
    'login_subtitle': 'Google கணக்கை இணைக்கவும் அல்லது ஆஃப்லைனில் தொடரவும்.',
    'enter_name': 'உங்கள் பெயர்',
    'sign_in': 'ஆஃப்லைனில் தொடரவும்',
    'greeting': 'வணக்கம்,',
    'start_scan': 'விரைவு ஸ்கேன்',
    'start_scan_sub': 'எதையும் ஸ்கேன் செய்து உடனே எக்ஸெல் / Google Sheet-ஆக மாற்றவும்',
    'quick_actions': 'ஸ்கேன் வகைகள்',
    'mode_table': 'அட்டவணை',
    'mode_document': 'படிவம் / உரை',
    'mode_single': 'ஒற்றை மதிப்பு',
    'recent_sessions': 'சமீபத்திய ஷீட்கள்',
    'setup_scan': 'ஷீட் & ஸ்கேன் அமைப்பு',
    'pick_excel': 'இலக்கு ஷீட்',
    'choose_excel_source': 'ஷீட் வகையைத் தேர்ந்தெடுக்கவும்',
    'excel_source_prompt': 'உள்ளூர் எக்ஸெல், Google Sheet தேர்வு செய் அல்லது புதிய ஷீட் உருவாக்கு.',
    'normal_excel': 'உள்ளூர் எக்ஸெல் (.xlsx / .csv)',
    'normal_excel_sub': 'தொலைபேசியில் உள்ள கோப்பைத் தேர்வு செய்',
    'google_excel': 'Google கணக்கு ஷீட்',
    'google_excel_sub': 'Google Drive அல்லது Sheet இணைப்பைத் தேர்வு செய்',
    'create_sample_excel': 'புதிய ஷீட் உருவாக்கு',
    'select_column': 'எக்ஸெல் நெடுவரிசை',
    'value_type': 'மதிப்பு வகை',
    'saved_templates': 'சேமித்த டெம்ப்ளேட்',
    'save_as_template': 'டெம்ப்ளேட்டாக சேமி',
    'launch_scanner': 'கேமரா ஸ்கேனர் திற',
    'dark_hall': 'குறைந்த ஒளி',
    'flash': 'ஃபிளாஷ்',
    'auto_capture': 'தானியங்கி',
    'capture': 'ஸ்கேன்',
    'demo_sample': 'மாதிரி ஸ்கேன்',
    'confirm': 'ஷீட்டில் சேமி',
    'edit': 'திருத்து',
    'retake': 'மீண்டும் எடு',
    'voice_confirm': 'குரல்',
    'low_conf_warning': 'சிவப்பு எழுத்துகளை மட்டும் ஒருமுறை சரிபார்க்கவும்.',
    'files_title': 'ஷீட்கள் & ஸ்கேன் பதிவுகள்',
    'search_hint': 'ஸ்கேன் செய்த பதிவுகளைத் தேடு...',
    'filter_options': 'வடிகட்டி & வரிசை',
    'reset': 'மீட்டமை',
    'apply_filters': 'பயன்படுத்து',
    'clear_all': 'அனைத்தும் நீக்கு',
    'all': 'அனைத்தும்',
    'needs_review': 'சரிபார்ப்பு தேவை',
    'low_confidence': 'குறைந்த நம்பகம்',
    'verified': 'சரிபார்க்கப்பட்டது',
    'profile_title': 'கணக்கு & அமைப்புகள்',
    'language': 'மொழி',
    'theme': 'வண்ணத் தோற்றம்',
    'cloud_backup': 'Google கணக்கு & ஒத்திசைவு',
    'security_lock': 'பாதுகாப்பு & PIN பூட்டு',
    'audit_history': 'திருத்த வரலாறு',
    'logout': 'வெளியேறு / கணக்கு மாற்று',
    'biometric_lock': 'கைரேகை / முகப் பூட்டு',
    'unlock_biometric': 'கைரேகை மூலம் திற',
    'biometric_reason': 'திறக்க கைரேகை அல்லது முகத்தைச் சரிபார்க்கவும்',
    'app_locked': 'செயலி பூட்டப்பட்டுள்ளது',
    'use_pin_instead': 'PIN எண்ணைப் பயன்படுத்து',
    'enter_pin': 'PIN உள்ளிடவும்',
    'unlock_with_pin': 'PIN மூலம் திறக்கவும்',
    'appearance': 'தோற்றம் & வண்ணம்',
    'theme_color': 'செயலி வண்ணத் தீம்',
    'scanner_ocr_prefs': 'ஸ்கேனர் & விரைவு மாற்றம்',
    'general_section': 'பொது',
    'scanner_section': 'ஸ்கேனர்',
    'security_section': 'பாதுகாப்பு & தரவு',
    'large_text': 'பெரிய எழுத்து',
    'quick_save': 'விரைவு சேமிப்பு',
    'quick_save_sub': 'மீண்டும் ஸ்கேன் செய்யும்போது நேரடியாக சேமி',
    'auto_scan': 'தானியங்கி ஸ்கேன்',
    'auto_scan_sub': 'நிலையான பக்கங்களைத் தானாக எடு',
    'enhance_image': 'படத் தெளிவு',
    'enhance_image_sub': 'குறைந்த ஒளி & மங்கலைச் சரிசெய்',
    'voice_readback': 'குரல் வாசிப்பு',
    'app_lock': 'செயலி பூட்டு',
    'change_pin': 'PIN மாற்று',
    'saved_templates_title': 'சேமித்த டெம்ப்ளேட்கள்',
    'advanced': 'மேம்பட்டவை',
    'advanced_sub': 'கிளவுட் ஒத்திசைவு, அனுமதி & வரலாறு',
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
