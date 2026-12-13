<div align="center">

![Smart Excel Scan Hero Banner](docs/images/hero_banner.jpg)

# Smart Excel Scan — Scan-to-Sheet Automation

**Universal mobile-first AI/OCR document & table scanner that converts tables, bills, receipts, forms, and text straight into local `.xlsx` Excel workbooks and Google Sheets—with Google Account Drive sync, AES-256 encrypted proof archiving, and bilingual (English / தமிழ்) voice confirmation.**

[![Flutter](https://img.shields.io/badge/Flutter-%3E%3D3.38.0-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-%5E3.10.0-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev)
[![Android](https://img.shields.io/badge/Android-API%2024%2B-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://developer.android.com)
[![APK Size](https://img.shields.io/badge/Release%20APK-17.5--18.9%20MB-2E7D32?style=for-the-badge)](#getting-started)
[![SQLite](https://img.shields.io/badge/Offline%20DB-SQLite%207%20Tables-003B57?style=for-the-badge&logo=sqlite&logoColor=white)](https://www.sqlite.org)
[![Security](https://img.shields.io/badge/Vault-AES--256--CBC%20%2B%20Biometric-6A1B9A?style=for-the-badge)](#security-encryption--sheet-access)
[![Bilingual](https://img.shields.io/badge/UI%20%26%20Voice-English%20%7C%20Tamil-FF6F00?style=for-the-badge)](#bilingual-ui-voice--exports)

[Overview](#overview) • [Visual Workflows](#visual-end-to-end-workflows) • [User Flow](#user-journey--screen-navigation-flow) • [Architecture](#system-architecture) • [OCR & Popup Flow](#scan-to-sheet-ocr-pipeline) • [Security & Access](#security-encryption--sheet-access) • [Excel & Google Sheets](#excel--google-sheets-automation) • [Database](#offline-sqlite-database-schema) • [Getting Started](#getting-started)

</div>

---

## Overview

**Smart Excel Scan** (`smart_mark_scan`) turns any physical paper document—tables, invoices, receipts, forms, lists, ID codes, or single cell values—into structured **Excel (`.xlsx`)** and **Google Sheets** rows in seconds, minimizing manual typing whether you work offline or signed in with your Google Account.

### Why Smart Excel Scan?

| Everyday Data-Entry Challenge | Smart Excel Scan Solution |
| :--- | :--- |
| **Slow manual typing into spreadsheets** | Scan tables, forms, receipts, or single values and convert them straight into Excel/Google Sheets with a full **Undo / Redo** stack. |
| **Choosing destination on every scan** | **Scan-to-Sheet Popup** (`ScanToSheetPopup`) lets you pick or create a **Sheet**, choose/add a **Worksheet Tab**, map **Target Columns**, and toggle **Match Key vs Append** in one tap. |
| **Noisy OCR on numbers & codes** | Highlights lower-confidence digits (`< 0.78`) for quick review, normalizes typed columns (`text`, `number`, `date`, `idCode`, `yesNo`), and remembers OCR corrections in SQLite. |
| **Glare, shadows & tilted pages** | Background `Isolate.run` CV pipeline (`ImageProcessingService`) handles auto-deskew (`±15°`), low-light/gamma enhancement, `3x3` sharpening, and ROI cropping at 60fps. |
| **Works offline or online with Google Drive** | Bundles on-device ML Kit OCR, Document Scanner & Barcode scanning; signs in with Google (`GoogleAuthService`) to browse/create/sync Drive `.xlsx` and Google Sheets or fall back offline cleanly. |
| **Document privacy & accountability** | Optional **Biometric + SHA-256 PIN lock**, **AES-256-CBC** `.jpg.enc` proof archiving, sheet ownership/access policies (`Edit`, `View Only`, `Restricted`), and audit history. |

---

## Visual End-to-End Workflows

### 1. Five-Stage Scan-to-Sheet Processing Pipeline

![Smart Excel Scan End-to-End Processing Pipeline](docs/images/workflow_diagram.jpg)

### 2. Mobile User Flow (Sign-In → Scan → Popup Map & Verify → Sync & Export)

![Smart Excel Scan Mobile User Flow](docs/images/ui_flow_showcase.jpg)

---

## User Journey & Screen Navigation Flow

The app disables runtime font fetching (`GoogleFonts.config.allowRuntimeFetching = false` in [main.dart](lib/main.dart)), loads Material 3 light/dark themes ([app_theme.dart](lib/core/theme/app_theme.dart)), and keeps every workflow mobile-first across 4 main tabs:

```mermaid
flowchart LR
    Splash["SplashOnboardingScreen: EN / Tamil Picker + 3-Slide Guide"] --> Login["LoginScreen: Continue with Google or Offline"]
    Login --> Shell["MainShell: 4-Tab NavigationBar"]

    Shell --> Home["Tab 1: HomeScreen - Quick Scan CTA, Active Sheet, Scan Modes"]
    Shell --> Scan["Tab 2: ScanScreen - CameraX, Flash, Low Light, Auto Convert"]
    Shell --> Files["Tab 3: FilesScreen - Scanned Entries, Decrypted Proofs, Sheets & Drive"]
    Shell --> Settings["Tab 4: ProfileSettingsScreen - Google Sync, Scanner Prefs, Theme, Security"]

    Home -->|"Switch / New Sheet"| Setup["SetupScreen: Local .xlsx, Google Drive/Link, New Sheet"]
    Setup -->|"Open Scanner"| Scan

    Scan -->|"Scan Complete"| Popup["ScanToSheetPopup: Pick/Create Sheet & Tab, Map Columns, Save"]
    Scan -->|"Single Review"| ResultSheet["ResultBottomSheet: Confidence Check, EN/TA Voice, Save"]
    Scan -->|"Grid Tune"| TableEd["TableEditorScreen: Draggable Dividers, Multi-Page, Batch Save"]
    Scan -->|"Custom Box"| AreaDes["TemplateDesignerScreen: Drag Scan Region & Save Template"]

    Popup -->|"Write .xlsx / Push Google Sheet"| Files
    ResultSheet -->|"Encrypt Proof & Write Row"| Files
    TableEd -->|"Batch Write Rows"| Files
```

---

## System Architecture

Smart Excel Scan follows a clean layered architecture separating **Core UI Tokens**, **Domain Rules**, **Data & Cloud Services**, and **Riverpod State Management**:

```mermaid
flowchart TB
    subgraph Presentation["Presentation & Core UI (lib/presentation & lib/core)"]
        Screens["Screens & Popups: Home, Scan, Files, Settings, Setup, ScanToSheetPopup, DrivePicker, TableEditor, TemplateDesigner, ResultSheet"]
        Providers["Riverpod Notifiers: authProvider, workspaceProvider, localeProvider, themeModeProvider, colorPaletteProvider, appSettingsProvider"]
        CoreUI["Material 3 Theme & Widgets: AppTheme, SmartCard, ProgressRing, StatusPill, ShimmerLoader, TopPullDownDrawer"]
        L10n["AppLocalizations: Live English 'en' & Tamil 'ta' Dictionary"]
    end

    subgraph Domain["Domain Layer - Pure Dart (lib/domain)"]
        Entities["Entities: User, Scanning, Templates, Governance, Reports"]
        Contracts["Contracts: LocalStorageRepository & AuthRepository"]
        ValEngine["ValidationEngine: OCR Cleanup, Typed Column Validation & Duplicate Detection"]
    end

    subgraph Data["Data & Platform Services (lib/data)"]
        SQLite["LocalDatabase & SqliteStorageRepository: 7 Tables + Quick Starter Sheet"]
        CV["ImageProcessingService & TableDetectorService: Isolate.run CV & Grid Projection"]
        OCR["OcrService: ML Kit TextRecognizer, DocumentScanner, BarcodeScanner & Key-Value Extraction"]
        Excel["ExcelService: .xlsx Read/Write, Create Sheet/Tab, Key Match/Append, Undo/Redo, CSV"]
        Google["GoogleAuthService & GoogleSheetsService: OAuth2 Drive Picker, 401 Refresh & Live Sheet Sync"]
        Access["SheetAccessService & AuthSecurityService: Ownership Policies, AES-256-CBC, Biometrics & PIN"]
        Extras["PdfReportService, TtsVoiceService & SyncBackupRepository: A4 PDF, EN/TA Voice & Encrypted Backups"]
    end

    Screens --> Providers
    Screens --> CoreUI
    Screens --> L10n
    Providers --> Contracts
    Providers --> ValEngine
    Providers --> CV
    Providers --> OCR
    Providers --> Excel
    Providers --> Google
    Providers --> Access
    Providers --> Extras
    SQLite -.->|"implements"| Contracts
    Access -.->|"implements"| Contracts
    CV --> Access
    OCR --> ValEngine
    Google --> Excel
    Extras --> Access
```

---

## Scan-to-Sheet & OCR Pipeline

Heavy image enhancement and table grid projection run inside background Dart isolates (`Isolate.run`) so CameraX preview stays responsive, and scanned output flows into **ScanToSheetPopup** (or instant auto-save when `Auto` / `skipPopupQuickConvert` is enabled):

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant UI as ScanScreen
    participant CV as ImageProcessingService (Isolate)
    participant ML as OcrService / TableDetectorService
    participant Val as ValidationEngine
    participant Pop as ScanToSheetPopup / Sheet
    participant TTS as TtsVoiceService
    participant XLS as ExcelService
    participant GSheet as GoogleSheetsService
    participant DB as SqliteStorageRepository

    User->>UI: Capture Table, Document, Receipt, or Cell (Camera, Doc Scan, Gallery, Sample)
    UI->>CV: processForOcr(bytes, selectedArea, autoFixLowLight, autoDeskew)
    CV-->>UI: ProcessedScanImage (enhanced bytes, cropped ROI, quality metrics)

    alt ScanMode == table
        UI->>ML: detectTableGrid(enhancedBytes)
        ML-->>UI: DetectedTableGrid (headers, rowDividers, colDividers, cells)
        UI->>Pop: Open ScanToSheetPopup (or auto-save if Auto Convert ON)
    else ScanMode == document or singleValue
        UI->>ML: recognizeFromBytes(croppedBytes, valueType, ocrCorrections)
        ML-->>UI: OcrRecognitionResult (detectedKey, filteredValue, keyValues, confidences)
        UI->>Val: validateValue & check duplicate key
        Val-->>UI: ValidationOutcome (normalizedValue, issues)
        UI->>Pop: Open ScanToSheetPopup (select Sheet, Tab, Columns, Match Key / Append)
    end

    User->>Pop: Pick/Create Sheet & Tab, Verify Fields & Tap Convert
    Pop->>TTS: speakConfirmation(label, value, 'en' or 'ta')
    Pop->>XLS: Write / Append Row to Local .xlsx
    opt Linked Google Sheet Connected
        Pop->>GSheet: Push Cell Update or Append Rows (auto-refresh on 401)
    end
    Pop->>DB: saveScanResult + addAuditEntry + recordOcrCorrection
```

---

## Security, Encryption & Sheet Access

Every confirmed scan, cropped proof image, and cloud backup bundle passes through on-device encryption and sheet access governance:

```mermaid
flowchart LR
    Key["FlutterSecureStorage: Persistent 256-bit AES Key"] --> AES["AuthSecurityService: AES-256-CBC + Random 16-Byte IV"]
    Proof["Cropped Proof Image"] --> AES --> EncImg["Encrypted Vault: .jpg.enc"]
    Backup["Sessions + Results + Audit JSON"] --> AES --> EncBak["Staged Backup: .smsbackup.enc"]

    Gate["App Lock: local_auth Biometric OR Salted SHA-256 PIN"] --> Policy["SheetAccessService: Owner vs Member Policy"]
    Policy -->|"Edit / View Only / Restricted"| Audit["AuditEntry: Old -> New Value + Actor + Timestamp"]

    Match["Key Match OR Row Append"] --> XlsxWrite["ExcelService: Update .xlsx + GoogleSheetsService Sync"]
    XlsxWrite --> Undo["ExcelUndoEntry Stack: Instant Undo / Redo"]
```

### Security & Access Specifications

| Layer | Implementation | Details |
| :--- | :--- | :--- |
| **Proof & Backup Encryption** | `AuthSecurityService` ([auth_security_service.dart](lib/data/services/auth_security_service.dart)) | Generates a 256-bit (32-byte) AES key stored in `FlutterSecureStorage`, prepends a fresh 16-byte random IV per payload, and encrypts cropped proofs (`.jpg.enc`) and backups (`.smsbackup.enc`). |
| **Optional Biometric & PIN Lock** | `local_auth` + `crypto` | Disabled by default for instant quick-scanning; can be toggled on in Settings with fingerprint/face unlock and salted `SHA-256` PIN fallback (`smart_mark_scan::<pin>`). |
| **Sheet Ownership & Access** | `SheetAccessService` ([sheet_access_service.dart](lib/data/services/sheet_access_service.dart)) | Supports `Role.owner` and `Role.member` with configurable `SheetAccessMode` (`edit`, `viewOnly`, `restricted`) per workbook or Google Spreadsheet. |
| **Edit Audit Trail** | `AuditEntry` ([governance.dart](lib/domain/entities/governance.dart)) | Logs field edits (`oldValue → newValue`), user identity, reason, and timestamp cleanly. |

---

## Excel & Google Sheets Automation

### Typed Column Validation (`ColumnValueType`)
Handled by `ValidationEngine` ([validation_engine.dart](lib/domain/services/validation_engine.dart)):

| `ColumnValueType` | Normalization & OCR Cleanup | Validation Rules |
| :--- | :--- | :--- |
| **`text`** | Collapses repeated whitespace; optional uppercase | Accepts any non-blank text value |
| **`number`** | Maps `O/o → 0`, `l/I → 1`, `S → 5`, `B → 8`; keeps sign & decimal | Accepts integers, decimals, and signed numbers with optional min/max bounds |
| **`date`** | Converts `DD/MM/YYYY`, `DD.MM.YYYY`, `YYYY-MM-DD` → `DD-MM-YYYY` | Validates real calendar month/day bounds |
| **`idCode`** | Strips whitespace & uppercases (`inv 101 → INV101`) | Matches keys across rows and flags duplicate keys |
| **`yesNo`** | Uppercases input | Accepts `YES`, `NO`, `Y`, `N`, `P`, `AB` |

### Sample Starter Workbook & Auto-Mapping (`ExcelService` & `GoogleSheetsService`)
`ExcelService` ([excel_service.dart](lib/data/services/excel_service.dart)) inspects headers automatically (`autoMapHeaders`), creates new workbooks (`createNewWorkbook`) and worksheet tabs (`createNewSheetTab`), matches key columns case-insensitively or appends new rows cleanly (`writeTableRows`, `writeCellByKeyOrAppend`), and maintains an `ExcelUndoEntry` Undo/Redo stack:

| Row | Col A (`ID`) | Col B (`Item`) | Col C (`Amount`) | Col D (`Date`) |
| :---: | :--- | :--- | :---: | :---: |
| **1** | `INV-101` | `Office Supplies` | `1250` | `13-12-2026` |
| **2** | `INV-102` | `Printer Ink` | `840` | `13-12-2026` |

- **Google Account & Drive Integration ([google_auth_service.dart](lib/data/services/google_auth_service.dart), [google_sheets_service.dart](lib/data/services/google_sheets_service.dart), [google_drive_picker_sheet.dart](lib/presentation/widgets/google_drive_picker_sheet.dart))**:
  - One-tap Google Sign-In (`google_sign_in` v7) + Drive/Sheets OAuth2 scope authorization (`drive.file`, `drive.readonly`, `spreadsheets`).
  - Browse/search Google Drive `.xlsx` and Google Spreadsheets, create new cloud Google Sheets (`createGoogleSpreadsheet`), push row/cell updates (`PUT` / `append` with automatic `401` token refresh), and export via Drive OAuth fallback when public export is restricted.

### Bilingual UI, Voice & Exports
- **Bilingual UI ([app_localizations.dart](lib/presentation/l10n/app_localizations.dart))**: Live switch between **English (`en`)** and **Tamil (`ta`)** across navigation tabs, onboarding, login, scanner, sheets/entries, and settings, plus a 1.15x large-text accessibility toggle.
- **Voice Readback ([tts_voice_service.dart](lib/data/services/tts_voice_service.dart))**: Hands-free spoken confirmation via `flutter_tts` in `en-IN` and `ta-IN`.
- **A4 PDF & CSV Export ([pdf_report_service.dart](lib/data/services/pdf_report_service.dart))**: Generates clean A4 summary PDFs and CSV/XLSX shares via `printing` and `share_plus`.

---

## Offline SQLite Database Schema

`LocalDatabase` ([local_database.dart](lib/data/datasources/local_database.dart)) manages `smart_excel_scan.db` across **7 focused tables** and seeds a ready-to-use `Quick Scan Sheet` session (`SES-QUICK-01`) on first launch:

```mermaid
erDiagram
    SCAN_SESSIONS ||--o{ SCAN_RESULTS : contains
    SCAN_SESSIONS ||--o{ AUDIT_ENTRIES : logs
    SCAN_SESSIONS {
        string id PK
        string title
        string excel_file_path
        string sheet_name
        string target_column
        string key_column_letter
        string value_type
        string mode
        int scanned_count
        string owner_id
        int is_synced
    }
    SCAN_RESULTS {
        string id PK
        string session_id FK
        string row_key
        string row_label
        string barcode_value
        string raw_ocr_text
        string confirmed_value
        string value_type
        real overall_confidence
        string cropped_image_path
        int excel_row_index
        string target_column
        string extra_column_values_json
        int is_encrypted_proof
    }
    AUDIT_ENTRIES {
        string id PK
        string session_id FK
        string record_key
        string field_name
        string old_value
        string new_value
        string changed_by_user_id
        string changed_by_user_name
        string reason
        string timestamp
    }
    AREA_TEMPLATES {
        string id PK
        string json_data
    }
    TABLE_TEMPLATES {
        string id PK
        string json_data
    }
    OCR_CORRECTIONS {
        string id PK
        string user_id
        string raw_ocr
        string corrected_value
    }
    SYNC_QUEUE {
        string id PK
        string payload_type
        string reference_id
        string provider
        int is_completed
        int retry_count
    }
```

---

## Tech Stack & Project Structure

| Layer | Packages & Libraries |
| :--- | :--- |
| **Framework & State** | Flutter (`>=3.38.0`), Dart (`^3.10.0`), `flutter_riverpod`, `flutter_localizations`, `intl` |
| **Vision, Camera & OCR** | `google_mlkit_text_recognition`, `google_mlkit_document_scanner`, `google_mlkit_barcode_scanning`, `camera`, `image_picker`, `image` |
| **Excel, Sheets, CSV & PDF** | `excel`, `csv`, `pdf`, `printing`, `file_picker`, `share_plus`, `google_sign_in` |
| **Database & Security** | `sqflite`, `sqflite_common_ffi`, `path`, `path_provider`, `encrypt`, `crypto`, `flutter_secure_storage`, `local_auth`, `permission_handler` |
| **UI & Voice** | `google_fonts`, `flutter_tts`, `uuid` |

### Additional Documentation
- [Quick User Guide](docs/USER_GUIDE.md) — Step-by-step Scan-to-Sheet workflow for tables, receipts, forms, Excel, and Google Sheets.
- [Implementation Status & Checklist](docs/IMPLEMENTATION_STATUS.md) — Component summary, Android release APK build optimization, and verified test results.

<details>
<summary><strong>Expand Full Project Directory Tree</strong></summary>

```text
Smart Excel/
├── android/
│   ├── app/
│   │   ├── build.gradle.kts               # com.smartmarkscan.app, minSdk 24, R8 shrink, EN/TA resConfigs
│   │   ├── proguard-rules.pro             # Targeted Flutter/plugin keep rules for <20 MB APK
│   │   └── src/main/
│   │       ├── AndroidManifest.xml        # Smart Excel Scan, Camera, Storage, Biometric, ML Kit deps
│   │       ├── kotlin/com/smartmarkscan/app/MainActivity.kt
│   │       └── res/values/strings.xml     # Google OAuth Web Client ID resource
│   ├── build.gradle.kts
│   ├── gradle.properties
│   └── settings.gradle.kts
├── docs/
│   ├── USER_GUIDE.md                      # Scan-to-Sheet quick-start walkthrough
│   ├── IMPLEMENTATION_STATUS.md           # Architecture, APK size & verification checklist
│   └── images/
│       ├── hero_banner.jpg                # README hero banner
│       ├── workflow_diagram.jpg           # 5-stage processing pipeline infographic
│       └── ui_flow_showcase.jpg           # 4-screen mobile user flow showcase
├── lib/
│   ├── main.dart                          # Offline font guard + ProviderScope entry point
│   ├── app.dart                           # SmartMarkScanApp, light/dark themes, EN/TA localization
│   ├── core/
│   │   ├── theme/app_theme.dart           # Material 3 design tokens & 5 color presets
│   │   └── widgets/
│   │       ├── common_cards.dart          # SmartCard, ProgressRing, StatusPill
│   │       ├── empty_state_view.dart      # Actionable empty & permission views
│   │       ├── shimmer_loader.dart        # 60fps skeleton shimmer loader
│   │       └── top_pull_down_drawer.dart  # Mobile bottom sheets & pickers
│   ├── domain/
│   │   ├── entities/                      # governance, reports, scanning, templates, user
│   │   ├── repositories/repositories.dart # LocalStorageRepository & AuthRepository
│   │   └── services/
│   │       └── validation_engine.dart     # OCR cleanup, typed column rules & duplicate checks
│   ├── data/
│   │   ├── datasources/local_database.dart        # SQLite schema (7 tables)
│   │   ├── repositories/
│   │   │   ├── local_storage_repository.dart      # SqliteStorageRepository + quick-start seed
│   │   │   └── sync_backup_repository.dart        # AES-256 .smsbackup.enc staging & sync
│   │   └── services/
│   │       ├── auth_security_service.dart         # AES-256-CBC, SHA-256 PIN, biometrics
│   │       ├── excel_service.dart                 # .xlsx read/write, new sheet/tab, key match/append
│   │       ├── google_auth_service.dart           # Google Sign-In v7 & Drive OAuth API client
│   │       ├── google_sheets_service.dart         # Google Sheets sync, create sheet & offline mirror
│   │       ├── image_processing_service.dart      # Isolate CV pipeline + .jpg.enc proof vault
│   │       ├── ocr_service.dart                   # ML Kit OCR, Doc Scanner, Barcode, key-value parse
│   │       ├── pdf_report_service.dart            # Clean A4 sheet summary PDFs & sharing
│   │       ├── permission_service.dart            # Camera & scoped storage permissions
│   │       ├── sheet_access_service.dart          # Workbook ownership & access policy guard
│   │       ├── table_detector_service.dart        # Isolate grid projection + multi-page append
│   │       └── tts_voice_service.dart             # English (en-IN) & Tamil (ta-IN) TTS
│   └── presentation/
│       ├── l10n/app_localizations.dart            # EN & TA string dictionary
│       ├── navigation/main_shell.dart             # 4-tab IndexedStack NavigationBar
│       ├── providers/app_providers.dart           # Riverpod providers & WorkspaceNotifier
│       ├── screens/
│       │   ├── splash_onboarding_screen.dart      # Language picker & 3-slide onboarding
│       │   ├── login_screen.dart                  # Continue with Google or Offline
│       │   ├── home_screen.dart                   # Quick Scan CTA, Active Sheet, Scan Modes
│       │   ├── setup_screen.dart                  # Local .xlsx, Google Sheet, New Sheet setup
│       │   ├── scan_screen.dart                   # CameraX, Doc Scan, Gallery, Auto Convert
│       │   ├── result_bottom_sheet.dart           # Key/Value review, voice, Excel save
│       │   ├── table_editor_screen.dart           # Interactive table grid & column mapping
│       │   ├── template_designer_screen.dart      # Custom scan region designer
│       │   ├── files_screen.dart                  # Scanned entries search, proofs & Sheets tab
│       │   └── profile_settings_screen.dart       # Google sync, scanner prefs, theme & security
│       └── widgets/
│           ├── biometric_lock_overlay.dart        # Biometric & PIN resume lock overlay
│           ├── excel_preview_sheet.dart           # Sheet preview, headers & undo controls
│           ├── google_drive_picker_sheet.dart     # Google Sign-In & Drive workbook browser
│           ├── scan_to_sheet_popup.dart           # Sheet/Tab/Column selection & Create New Sheet popup
│           └── sheet_access_dialog.dart           # Sheet ownership & access mode dialog
├── test/
│   ├── auto_capture_excel_test.dart
│   ├── google_auth_drive_test.dart
│   ├── google_sheets_excel_test.dart
│   ├── image_table_cv_test.dart
│   ├── mobile_filter_drawer_test.dart
│   ├── ocr_excel_security_test.dart
│   ├── sheet_access_ownership_test.dart
│   ├── top_level_features_test.dart
│   ├── validation_engine_test.dart
│   └── widget_ui_test.dart
├── analysis_options.yaml
└── pubspec.yaml
```

</details>

---

## Getting Started

### Prerequisites
- **Flutter SDK**: `>= 3.38.0`
- **Dart SDK**: `^3.10.0`
- **Android Toolchain**: Android API `24+` (`minSdk = 24`), JDK `17`

### Run & Build Compact Release APK (< 20 MB)

```bash
# 1. Clone the repository
git clone https://github.com/nanthishvaran17/Smart-Excel-Automation.git
cd Smart-Excel-Automation

# 2. Fetch Flutter packages
flutter pub get

# 3. Verify static analysis & tests
flutter analyze lib test
flutter test

# 4. Build split release APKs under 20 MB
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/app/outputs/symbols
```

> Release split APK sizes verified locally: `app-armeabi-v7a-release.apk` (**17.50 MB**), `app-arm64-v8a-release.apk` (**18.86 MB**), `app-x86_64-release.apk` (**19.47 MB**).

### Test Suites Included (`test/`) — 50 Passing Tests

| Test File | Coverage |
| :--- | :--- |
| [auto_capture_excel_test.dart](test/auto_capture_excel_test.dart) | Auto-Convert mode on `ScanScreen` saving directly to `.xlsx` without popup |
| [google_auth_drive_test.dart](test/google_auth_drive_test.dart) | Google Sign-In restore, Drive list/download/upload/PATCH, 401 refresh & `GoogleDrivePickerSheet` |
| [google_sheets_excel_test.dart](test/google_sheets_excel_test.dart) | Google Sheet URL parsing, offline mirror `.xlsx` creation & sync |
| [image_table_cv_test.dart](test/image_table_cv_test.dart) | Isolate low-light/skewed/blurry image enhancement & table grid projection |
| [mobile_filter_drawer_test.dart](test/mobile_filter_drawer_test.dart) | `SetupScreen` column picker & `EntriesFilterState` / `SessionsFilterState` |
| [ocr_excel_security_test.dart](test/ocr_excel_security_test.dart) | OCR correction lookup, confidence scoring, `.xlsx` auto-map & AES-256 roundtrip |
| [sheet_access_ownership_test.dart](test/sheet_access_ownership_test.dart) | `SheetAccessService` ownership & edit/view/restricted guards |
| [top_level_features_test.dart](test/top_level_features_test.dart) | Cloud backup staging, A4 `PdfReportService`, `TemplateDesignerScreen` & starter DB |
| [validation_engine_test.dart](test/validation_engine_test.dart) | OCR cleanup, `text`/`number`/`date`/`idCode`/`yesNo` validation & duplicate detection |
| [widget_ui_test.dart](test/widget_ui_test.dart) | Multi-viewport responsive tests (`LoginScreen`, `ScanToSheetPopup`, `MainShell`, Tamil + 1.15x font) |

---

## Contributing

Contributions for new spreadsheet adapters, OCR post-processors, and cloud storage providers (`CloudBackupProvider`) are welcome!

1. Fork the repository and create a feature branch (`git checkout -b feat/your-feature`)
2. Run `flutter analyze lib test` and `flutter test` before committing
3. Open a Pull Request describing your changes and test coverage
