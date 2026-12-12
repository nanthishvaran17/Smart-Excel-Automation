<div align="center">

![Smart Mark Scan Hero Banner](docs/images/hero_banner.jpg)

# Smart Mark Scan — Smart Excel Automation

**Offline-first AI/OCR college answer-booklet & mark-sheet scanner with automated `.xlsx` Excel population, CBCS SGPA/CGPA & grace-rule processing, AES-256 encrypted proof archiving, and bilingual (English / தமிழ்) voice confirmation.**

[![Flutter](https://img.shields.io/badge/Flutter-%3E%3D3.38.0-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-%5E3.10.0-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev)
[![Android](https://img.shields.io/badge/Android-API%2024%2B-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://developer.android.com)
[![SQLite](https://img.shields.io/badge/Offline%20DB-SQLite%2013%20Tables-003B57?style=for-the-badge&logo=sqlite&logoColor=white)](https://www.sqlite.org)
[![Security](https://img.shields.io/badge/Vault-AES--256--CBC%20%2B%20Biometric-6A1B9A?style=for-the-badge)](#security-encryption--rbac-governance)
[![Bilingual](https://img.shields.io/badge/UI%20%26%20Voice-English%20%7C%20Tamil-FF6F00?style=for-the-badge)](#bilingual-ui-localization--voice-confirmation)

[Overview](#overview) • [Visual Workflows](#visual-end-to-end-workflows) • [User Flow](#user-journey--screen-navigation-flow) • [Architecture](#system-architecture) • [OCR Pipeline](#booklet--table-ocr-pipeline) • [Security & Excel](#security-encryption--rbac-governance) • [CBCS Engine](#cbcs-grading-moderation--grace-engine) • [Database](#offline-sqlite-database-schema) • [Getting Started](#getting-started)

</div>

---

## Overview

**Smart Mark Scan** (`smart_mark_scan`) automates university and college examination mark entry directly from physical **answer booklets** and **tabular mark sheets** into institutional `.xlsx` Excel workbooks—with **zero internet dependency** inside valuation halls.

### Why Smart Mark Scan?

| Examination Hall Challenge | Smart Mark Scan Solution |
| :--- | :--- |
| **Manual Excel transcription errors** | Scans marks from booklets, tables, or single cells and writes directly into the matched **Register Number** row in `.xlsx` with a full **Undo / Redo** stack. |
| **Ambiguous handwritten digits** | Scores per-character confidence, highlights digits `< 0.78` (`7`/`1`, `5`/`S`, `8`/`B`, `0`/`O`, `2`/`Z`) in red, and learns staff-specific corrections in SQLite. |
| **Booklet totaling & high-risk mistakes** | Cross-checks question-wise mark sums against written totals and supports **two-pass Dual-Entry verification** for high-risk subjects. |
| **Dark halls, glare & tilted camera shots** | Runs a background `Isolate.run` CV pipeline (`ImageProcessingService`) for auto-deskew (`±15°`), low-light/gamma correction, `3x3` blur sharpening, and ROI cropping. |
| **Zero connectivity in exam halls** | Pre-bundles ML Kit OCR & Barcode models offline (`AndroidManifest.xml`), disables runtime font fetching (`main.dart`), and stores all data in `smart_mark_scan.db`. |
| **Institutional accountability & privacy** | Enforces Role-Based Access Control (`Staff`, `HOD`, `Exam Cell`), Biometric + SHA-256 PIN lock, **AES-256-CBC** `.jpg.enc` proof archiving, and full edit audit trails. |

---

## Visual End-to-End Workflows

### 1. Five-Stage Offline Processing Pipeline

![Smart Mark Scan End-to-End Processing Pipeline](docs/images/workflow_diagram.jpg)

### 2. Mobile User Flow (Login → Camera → Voice Verify → Analytics & Export)

![Smart Mark Scan Mobile User Flow](docs/images/ui_flow_showcase.jpg)

---

## User Journey & Screen Navigation Flow

The app starts offline (`GoogleFonts.config.allowRuntimeFetching = false` in [main.dart](lib/main.dart)), loads Material 3 light/dark themes ([app_theme.dart](lib/core/theme/app_theme.dart)), and guides staff through every stage:

```mermaid
flowchart LR
    Splash["SplashOnboardingScreen: EN / Tamil Picker + 3-Slide Guide"] --> Login["LoginScreen: Staff / HOD / Exam Cell + Biometric or PIN"]
    Login --> Shell["MainShell: 5-Tab NavigationBar"]

    Shell --> Home["Tab 1: HomeScreen - Start Scan CTA, Quick Modes, Pending Rings"]
    Shell --> Scan["Tab 2: ScanScreen - CameraX, Flash, Dark Hall, Auto-Capture"]
    Shell --> Files["Tab 3: FilesScreen - Search, Decrypted Proofs, Excel Inspector"]
    Shell --> Reports["Tab 4: ReportsScreen - KPI Grid, Charts, SGPA/CGPA, Exports"]
    Shell --> Profile["Tab 5: ProfileSettingsScreen - Language, Theme, AES Lock, Sync"]

    Home -->|"Select Mode / Sheet"| Setup["SetupScreen: Pick .xlsx or Sample, Map Columns & Templates"]
    Setup -->|"Open Camera"| Scan

    Scan -->|"Booklet / Single Value"| Sheet["ResultBottomSheet: Red Low-Conf Digits, AB/MP/WH, EN/TA Voice"]
    Scan -->|"Table Mode"| TableEd["TableEditorScreen: Draggable Dividers, Multi-Page, Batch Save"]

    Sheet -->|"Encrypt & Write"| Files
    TableEd -->|"Batch Write .xlsx"| Files
```

---

## System Architecture

Smart Mark Scan follows a clean layered architecture separating **Core UI Tokens**, **Domain Business Rules**, **Data & Platform Services**, and **Riverpod State Management**:

```mermaid
flowchart TB
    subgraph Presentation["Presentation & Core UI (lib/presentation & lib/core)"]
        Screens["10 Screens & Sheets: Splash, Login, Home, Setup, Scan, ResultSheet, TableEditor, Files, Reports, Profile"]
        Providers["Riverpod Notifiers: authProvider, workspaceProvider, localeProvider, themeModeProvider"]
        CoreUI["Material 3 Theme & Widgets: AppTheme, SmartCard, ProgressRing, StatusPill, ShimmerLoader"]
        L10n["AppLocalizations: Live English 'en' & Tamil 'ta' Dictionary"]
    end

    subgraph Domain["Domain Layer - Pure Dart (lib/domain)"]
        Entities["Entities: Academic, Scanning, Templates, Governance, Reports, User & RBAC"]
        Contracts["Contracts: LocalStorageRepository & AuthRepository"]
        ValEngine["ValidationEngine: OCR Cleanup, Bounds, Duplicate, Total Sum & Dual-Entry Checks"]
        ResEngine["ResultEngine: Moderation, Grace Rules, 10-Point CBCS Grade, SGPA/CGPA, Analytics"]
        Hooks["Future Scope Hooks: ObjectiveAutoGraderHook, PerformancePredictorHook, MultiInstitutionAdapter"]
    end

    subgraph Data["Data & Platform Services (lib/data)"]
        SQLite["LocalDatabase & SqliteStorageRepository: 13 Tables + Demo Seed"]
        CV["ImageProcessingService & TableDetectorService: Isolate.run CV & Grid Projection"]
        OCR["OcrService: ML Kit TextRecognizer, DocumentScanner, BarcodeScanner"]
        Excel["ExcelService: .xlsx Auto-Map, Row Match, Undo/Redo, CSV Export"]
        PDF["PdfReportService: Official A4 Mark Statements & Print Layout"]
        Sec["AuthSecurityService: AES-256-CBC, FlutterSecureStorage, Biometrics, PIN"]
        TTS["TtsVoiceService & PermissionService: en-IN / ta-IN Voice & Permissions"]
        Sync["SyncBackupRepository: AES-256 .smsbackup.enc Staging Queue"]
    end

    Screens --> Providers
    Screens --> CoreUI
    Screens --> L10n
    Providers --> Contracts
    Providers --> ValEngine
    Providers --> ResEngine
    Providers --> CV
    Providers --> OCR
    Providers --> Excel
    Providers --> PDF
    Providers --> TTS
    Providers --> Sync
    SQLite -.->|"implements"| Contracts
    Sec -.->|"implements"| Contracts
    CV --> Sec
    OCR --> ValEngine
    Sync --> Sec
    Sync --> Contracts
```

---

## Booklet & Table OCR Pipeline

Heavy image processing and table-line projection run in background Dart isolates (`Isolate.run`) so CameraX stays smooth at 60fps:

```mermaid
sequenceDiagram
    autonumber
    actor Staff as Staff / Examiner
    participant UI as ScanScreen
    participant CV as ImageProcessingService (Isolate)
    participant ML as OcrService / TableDetectorService
    participant Val as ValidationEngine
    participant Sheet as ResultBottomSheet
    participant TTS as TtsVoiceService
    participant XLS as ExcelService
    participant Sec as AuthSecurityService
    participant DB as SqliteStorageRepository

    Staff->>UI: Capture Booklet / Table (Camera, Gallery, or Sample)
    UI->>CV: processForOcr(bytes, selectedArea, autoFixLowLight, autoDeskew)
    CV-->>UI: ProcessedScanImage (enhanced bytes, cropped ROI, quality metrics)

    alt ScanMode == table
        UI->>ML: detectTableGrid(enhancedBytes)
        ML-->>UI: DetectedTableGrid (rowDividers, colDividers, cells)
        UI->>Staff: Open TableEditorScreen (multi-page append & batch .xlsx write)
    else ScanMode == booklet or singleValue
        UI->>ML: recognizeFromBytes(croppedBytes, valueType, handwritingCorrections)
        ML-->>UI: OcrRecognitionResult (filteredValue, regNo, barcode, digitConfidences)
        UI->>Val: isDuplicateBooklet & validateValue(...)
        Val-->>UI: ValidationOutcome (normalizedValue, issues)
        UI->>Sheet: Open ResultBottomSheet (highlight digits < 0.78 in red)
        Sheet->>TTS: speakConfirmation(regNo, value, 'en' or 'ta')
        Staff->>Sheet: Verify / Edit / Mark AB-MP-WH & Tap Confirm
        Sheet->>Sec: encryptBytes(croppedBytes) -> .jpg.enc
        Sheet->>XLS: writeCellByRegisterNumber(xlsxPath, regNo, col, value)
        Sheet->>DB: saveScanResult + addAuditEntry + recordHandwritingCorrection
    end
```

---

## Security, Encryption & RBAC Governance

Every confirmed scan, cropped proof image, and cloud staging archive passes through the on-device security and Excel automation pipeline:

```mermaid
flowchart LR
    Key["FlutterSecureStorage: Persistent 256-bit AES Key"] --> AES["AuthSecurityService: AES-256-CBC + Random 16-Byte IV"]
    Proof["Cropped Proof Image"] --> AES --> EncImg["Encrypted Vault: .jpg.enc"]
    Backup["Session + Results + Audit JSON"] --> AES --> EncBak["Staged Backup: .smsbackup.enc"]

    Auth["Login Gate: local_auth Biometric OR Salted SHA-256 PIN"] --> RBAC["RolePermissions Guard: Staff / HOD / Exam Cell"]
    RBAC --> Audit["Immutable AuditEntry: Old -> New Value + Actor + Reason"]

    Reg["Register No Match: e.g. 24CS001"] --> XlsxWrite["ExcelService: Write Cell to .xlsx Row"]
    XlsxWrite --> Undo["ExcelUndoEntry Stack: Instant Undo / Redo"]
```

### Security & Encryption Specifications

| Layer | Implementation | Details |
| :--- | :--- | :--- |
| **Proof & Backup Encryption** | `AuthSecurityService` ([auth_security_service.dart](lib/data/services/auth_security_service.dart)) | Generates a 256-bit (32-byte) AES key persisted in `FlutterSecureStorage`, prepends a fresh 16-byte random IV per payload, and encrypts cropped proofs (`.jpg.enc`) and backups (`.smsbackup.enc`). |
| **Biometric & PIN Lock** | `local_auth` + `crypto` | Supports fingerprint/device biometric unlock plus salted `SHA-256` PIN verification (`smart_mark_scan::<pin>`, default demo PIN `1234` until customized). |
| **Audit & Dual-Entry** | `AuditEntry` & `ValidationEngine` | Records every value edit with old/new value, user, role, reason, and timestamp; compares first-pass and second-pass scans for high-risk subjects. |

### Role-Based Access Control (`Role` & `RolePermissions`)

| Role | Scan & Edit Own Marks | View Audit Log | Approve Results | Configure Grace Rules | Export Official PDF | Revaluation |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Staff (`ஆசிரியர்`)** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **HOD (`துறைத் தலைவர்`)** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Exam Cell (`தேர்வுப் பிரிவு`)** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

---

## Excel Automation, Column Rules & Outputs

### Typed Column Validation (`ColumnValueType`)
Handled by `ValidationEngine` ([validation_engine.dart](lib/domain/services/validation_engine.dart)):

| `ColumnValueType` | Normalization & OCR Cleanup | Validation Rules |
| :--- | :--- | :--- |
| **`number`** | Maps `O/o → 0`, `l/I → 1`, `S → 5`, `B → 8`; keeps single decimal | Enforces `minMarks..maxMarks` or allows `AB`, `MP`, `WH` |
| **`registerNo`** | Strips whitespace & uppercases (`24cs 001 → 24CS001`) | Verifies student list membership & detects duplicate scans |
| **`date`** | Converts `DD/MM/YYYY`, `DD.MM.YYYY`, `YYYY-MM-DD` → `DD-MM-YYYY` | Validates real calendar month/day bounds |
| **`attendance`** | Uppercases input | Accepts `P` (Present) or `AB` (Absent) |
| **`grade`** | Strips spaces & uppercases | Restricts to `O`, `A+`, `A`, `B`, `C`, `RA` |
| **`text`** | Collapses repeated whitespace | Applies configurable uppercase transformation |

### Sample Workbook Layout & Auto-Mapping (`ExcelService`)
`ExcelService` ([excel_service.dart](lib/data/services/excel_service.dart)) inspects headers automatically (`autoMapHeaders`), matches Register Numbers case-insensitively to rows, updates cells in place with `ExcelUndoEntry` Undo/Redo support, and generates sample sheets like `CS301_EndSem_Marks.xlsx`:

| Row | Col A (`Register No`) | Col B (`Student Name`) | Col C (`External Mark (100)`) | Col D (`Internal (25)`) | Col E (`Grade`) | Col F (`Attendance`) |
| :---: | :--- | :--- | :---: | :---: | :---: | :---: |
| **1** | `24CS001` | `Aarav Krishnan` | `86` *(Booklet Scan)* | `22` | `O` | `P` |
| **2** | `24CS002` | `Divya Bharathi` | `94` *(Booklet Scan)* | `22` | `O` | `P` |
| **3** | `24CS003` | `Karthik Subramanian` | `37` *(Red digit 7 verified)* | `22` | `C` | `P` |
| **4** | `24CS004` | `Meenakshi Sundaram` | `AB` *(1-tap Absent)* | `22` | `RA` | `AB` |

### Bilingual UI, Voice, PDF Reports & Future Scope
- **Bilingual UI & Localization ([app_localizations.dart](lib/presentation/l10n/app_localizations.dart))**: Live toggle between **English (`en`)** and **Tamil (`ta`)** across navigation tabs, onboarding, login, camera controls, search, reports, and settings.
- **Voice Readback ([tts_voice_service.dart](lib/data/services/tts_voice_service.dart))**: Hands-free spoken confirmation via `flutter_tts`:
  - `en-IN`: *"Register 24CS001, mark 86"*
  - `ta-IN`: *"பதிவு எண் 24CS001, மதிப்பெண் 86"*
- **Official PDF Statements ([pdf_report_service.dart](lib/data/services/pdf_report_service.dart))**: Generates A4 mark statements with institution header, KPI summary strip, mark table, and signature lines for **Staff**, **HOD**, and **Controller of Examinations**.
- **Modular Future Scope Hooks ([future_hooks.dart](lib/domain/services/future_hooks.dart))**: Plug-in interfaces for OMR auto-grading (`ObjectiveAutoGraderHook`), ML cohort arrear-risk prediction (`PerformancePredictorHook` + `HeuristicPerformancePredictor`), and multi-college tenancy (`MultiInstitutionAdapter`).

---

## CBCS Grading, Moderation & Grace Engine

`ResultEngine` ([result_engine.dart](lib/domain/services/result_engine.dart)) evaluates semester marks deterministically using configurable institutional `GraceRule` settings:

```mermaid
flowchart TD
    Start["Input: Student, Subjects, Raw Marks, Absent Set, GraceRule, Prior SGPAs"] --> Absent{"Subject in Absent Set?"}
    Absent -- "Yes" --> Zero["Mark = 0.0, Grade = RA, Point = 0, Add to Arrears"]
    Absent -- "No" --> Mod["Apply Moderation Boost: clamp of raw + maxMarks x boost%"]

    Mod --> StrictGate{"applyOnlyIfPassingAllSubjects enabled?"}
    StrictGate -- "Yes" --> CheckAll{"Can semester grace budget clear ALL failed subjects?"}
    CheckAll -- "No" --> NoGrace["Skip Grace Allocation"]
    CheckAll -- "Yes" --> Alloc["Allocate Grace up to maxGracePerSubject & remainingSemesterGrace"]
    StrictGate -- "No" --> Alloc

    NoGrace --> Grade["Compute Percentage -> 10-Point CBCS Grade"]
    Alloc --> Grade
    Zero --> Sum["Accumulate Weighted Grade Points & Credits"]
    Grade --> Sum

    Sum --> Out["Compute SGPA, Cumulative CGPA & StudentResultSummary"]
```

### 10-Point CBCS Grading Scale

| Percentage Range | Grade Letter | Grade Point | Status |
| :--- | :---: | :---: | :--- |
| `90% – 100%` | **O** | `10` | Outstanding |
| `80% – 89.9%` | **A+** | `9` | Excellent |
| `70% – 79.9%` | **A** | `8` | Very Good |
| `60% – 69.9%` | **B** | `7` | Good |
| `50% – 59.9%` | **C** | `6` | Above Average |
| `passPercent – 49.9%` | **C** | `5` | Pass |
| `< passPercent` or `Absent` | **RA** | `0` | Re-Appear (Arrear) |

---

## Offline SQLite Database Schema

`LocalDatabase` ([local_database.dart](lib/data/datasources/local_database.dart)) manages `smart_mark_scan.db` across **13 tables** and seeds demo academic data (`CS301`, `CS302`, `CS303`, `MA301`, 8 students `24CS001`–`24CS008`, session `SES-DEMO-01`, grace rule, template, audit entry, and notification) on first launch:

```mermaid
erDiagram
    SUBJECTS ||--o{ SCAN_SESSIONS : tracks
    EXAMS ||--o{ SCAN_SESSIONS : schedules
    SCAN_SESSIONS ||--o{ SCAN_RESULTS : contains
    SCAN_SESSIONS ||--o{ AUDIT_ENTRIES : logs
    STUDENTS ||--o{ SCAN_RESULTS : matches
    SUBJECTS {
        string id PK
        string code
        string name
        int credits
        real max_marks
        real pass_marks
        int semester
        int is_high_risk
    }
    EXAMS {
        string id PK
        string name
        string academic_year
        string exam_date
        string exam_type
    }
    STUDENTS {
        string id PK
        string register_number UK
        string name
        string department
        int semester
        int excel_row_index
    }
    GRACE_RULES {
        string id PK
        string institution_id
        string name
        real pass_mark
        real max_grace_per_subject
        real max_total_grace_per_semester
        real moderation_boost_percent
        int apply_only_if_passing_all
    }
    SCAN_SESSIONS {
        string id PK
        string subject_id FK
        string exam_id FK
        string excel_file_path
        string target_column
        string value_type
        string mode
        int is_dual_entry_second_pass
        int is_synced
    }
    SCAN_RESULTS {
        string id PK
        string session_id FK
        string register_number
        string confirmed_value
        string special_status
        real overall_confidence
        string cropped_image_path
        int has_total_mismatch
        int has_dual_entry_mismatch
        int is_encrypted_proof
    }
    AUDIT_ENTRIES {
        string id PK
        string session_id FK
        string register_number
        string field_name
        string old_value
        string new_value
        string changed_by_role
        string reason
    }
    REVALUATION_RECORDS {
        string id PK
        string register_number
        string subject_code
        real old_mark
        real new_mark
        string reviewed_by
    }
    AREA_TEMPLATES {
        string id PK
        string json_data
    }
    TABLE_TEMPLATES {
        string id PK
        string json_data
    }
    HANDWRITING_CORRECTIONS {
        string id PK
        string staff_id
        string raw_ocr
        string corrected_value
    }
    NOTIFICATIONS {
        string id PK
        string title
        string target_role
        int is_read
    }
    SYNC_QUEUE {
        string id PK
        string payload_type
        string reference_id
        string provider
        int is_completed
    }
```

---

## Tech Stack & Project Structure

| Layer | Packages & Libraries |
| :--- | :--- |
| **Framework & State** | Flutter (`>=3.38.0`), Dart (`^3.10.0`), `flutter_riverpod`, `flutter_localizations`, `intl` |
| **Vision, Camera & OCR** | `google_mlkit_text_recognition`, `google_mlkit_document_scanner`, `google_mlkit_barcode_scanning`, `opencv_dart`, `camera`, `image_picker`, `image` |
| **Excel, CSV & PDF** | `excel`, `csv`, `pdf`, `printing`, `file_picker`, `share_plus` |
| **Database & Security** | `sqflite`, `sqflite_common_ffi`, `path_provider`, `encrypt`, `crypto`, `flutter_secure_storage`, `local_auth`, `permission_handler` |
| **UI, Charts & Voice** | `fl_chart`, `google_fonts`, `flutter_tts`, `uuid` |

### Additional Documentation
- [Staff Quick User Guide](docs/USER_GUIDE.md) — Step-by-step valuation hall workflow for Staff, HOD, and Exam Cell.
- [Implementation Status & Checklist](docs/IMPLEMENTATION_STATUS.md) — Component-by-component summary and pending device verification items.

<details>
<summary><strong>Expand Full Project Directory Tree</strong></summary>

```text
Smart Excel/
├── android/
│   ├── app/
│   │   ├── build.gradle.kts               # com.smartmarkscan.app, minSdk 24, Java 17
│   │   └── src/main/
│   │       ├── AndroidManifest.xml        # Camera, Media/Storage, Biometric, offline ML Kit deps
│   │       └── kotlin/com/smartmarkscan/app/MainActivity.kt
│   ├── build.gradle.kts
│   ├── gradle.properties
│   └── settings.gradle.kts
├── docs/
│   ├── USER_GUIDE.md                      # Staff quick-start walkthrough
│   ├── IMPLEMENTATION_STATUS.md           # Build & verification checklist
│   └── images/
│       ├── hero_banner.jpg                # README hero banner
│       ├── workflow_diagram.jpg           # 5-stage offline processing pipeline infographic
│       └── ui_flow_showcase.jpg           # 4-screen mobile user flow showcase
├── lib/
│   ├── main.dart                          # Offline font guard + ProviderScope entry point
│   ├── app.dart                           # MaterialApp, light/dark themes, EN/TA localization
│   ├── core/
│   │   ├── theme/app_theme.dart           # Material 3 design tokens (Royal Blue & Emerald)
│   │   └── widgets/
│   │       ├── common_cards.dart          # SmartCard, animated ProgressRing, StatusPill
│   │       ├── empty_state_view.dart      # Actionable empty & permission views
│   │       └── shimmer_loader.dart        # 60fps skeleton shimmer loader
│   ├── domain/
│   │   ├── entities/                      # academic, governance, reports, scanning, templates, user
│   │   ├── repositories/repositories.dart # LocalStorageRepository & AuthRepository
│   │   └── services/
│   │       ├── future_hooks.dart          # OMR grading, performance predictor, multi-institution hooks
│   │       ├── result_engine.dart         # CBCS grading, grace/moderation, SGPA/CGPA, analytics
│   │       └── validation_engine.dart     # OCR cleanup, type rules, duplicate & dual-entry checks
│   ├── data/
│   │   ├── datasources/local_database.dart        # SQLite schema (13 tables)
│   │   ├── repositories/
│   │   │   ├── local_storage_repository.dart      # SqliteStorageRepository + demo seed
│   │   │   └── sync_backup_repository.dart        # AES-256 .smsbackup.enc staging & sync
│   │   └── services/
│   │       ├── auth_security_service.dart         # AES-256-CBC, SHA-256 PIN, biometrics, RBAC
│   │       ├── excel_service.dart                 # .xlsx read/write, auto-map, undo/redo, CSV
│   │       ├── image_processing_service.dart      # Isolate CV pipeline + .jpg.enc proof vault
│   │       ├── ocr_service.dart                   # ML Kit OCR, Doc Scanner, Barcode, confidence
│   │       ├── pdf_report_service.dart            # Official A4 mark statement PDFs & printing
│   │       ├── permission_service.dart            # Camera & scoped storage permissions
│   │       ├── table_detector_service.dart        # Isolate grid projection + multi-page append
│   │       └── tts_voice_service.dart             # English (en-IN) & Tamil (ta-IN) TTS
│   └── presentation/
│       ├── l10n/app_localizations.dart            # EN & TA string dictionary
│       ├── navigation/main_shell.dart             # 5-tab IndexedStack NavigationBar
│       ├── providers/app_providers.dart           # Riverpod providers & WorkspaceNotifier
│       └── screens/
│           ├── splash_onboarding_screen.dart      # Language picker & 3-slide onboarding
│           ├── login_screen.dart                  # Role selector, biometric & PIN unlock
│           ├── home_screen.dart                   # Dashboard, Start Scan CTA, recent sessions
│           ├── setup_screen.dart                  # .xlsx picker, sample sheet, template setup
│           ├── scan_screen.dart                   # CameraX, flash, dark hall, auto-capture
│           ├── result_bottom_sheet.dart           # Digit confidence review, voice, Excel save
│           ├── table_editor_screen.dart           # Interactive table grid & batch .xlsx export
│           ├── files_screen.dart                  # Proof search, AES decryption & Excel sheet view
│           ├── reports_screen.dart                # KPIs, fl_chart, SGPA/CGPA, PDF/CSV/Excel export
│           └── profile_settings_screen.dart       # Language, theme, security, grace, audit & sync
├── test/
│   ├── ocr_excel_security_test.dart       # OCR corrections, Excel auto-map, AES-256 roundtrip
│   ├── result_engine_test.dart            # Grace marks, SGPA/CGPA, arrears, class analytics
│   ├── validation_engine_test.dart        # Column rules, dates, totals & dual-entry mismatches
│   └── widget_ui_test.dart                # Multi-viewport responsive LoginScreen widget tests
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

### Run Locally

```bash
# 1. Clone the repository
git clone https://github.com/nanthishvaran17/Smart-Excel-Automation.git
cd Smart-Excel-Automation

# 2. Fetch Flutter packages
flutter pub get

# 3. Verify static analysis
flutter analyze

# 4. Run unit & widget test suites
flutter test

# 5. Launch on a connected Android device or emulator
flutter run
```

### Test Suites Included (`test/`)

| Test File | Coverage |
| :--- | :--- |
| [validation_engine_test.dart](test/validation_engine_test.dart) | OCR noise cleanup, column type rules, date formatting, booklet total checks, duplicate & dual-entry mismatches |
| [result_engine_test.dart](test/result_engine_test.dart) | Moderation boost, grace mark caps, CBCS grades, SGPA/CGPA, arrear lists, class analytics |
| [ocr_excel_security_test.dart](test/ocr_excel_security_test.dart) | Staff handwriting correction lookup, digit confidence scoring, `.xlsx` auto-mapping, AES-256 encrypt/decrypt roundtrip |
| [widget_ui_test.dart](test/widget_ui_test.dart) | Multi-viewport (`360x640`, `412x915`, `800x1280`) responsive rendering of `LoginScreen` |

---

## Contributing

Contributions for institutional Excel adapters, OMR/ML extensions ([future_hooks.dart](lib/domain/services/future_hooks.dart)), and cloud OAuth storage providers (`CloudBackupProvider`) are welcome!

1. Fork the repository and create a feature branch (`git checkout -b feat/your-feature`)
2. Run `flutter analyze` and `flutter test` before committing
3. Open a Pull Request describing your changes and test coverage
