<div align="center">

![Smart Mark Scan Hero Banner](docs/images/hero_banner.jpg)

# Smart Mark Scan — Smart Excel Automation

**Offline-first AI/OCR college answer-booklet & mark-sheet scanner with automated `.xlsx` Excel population, CBCS SGPA/CGPA & grace-rule processing, AES-256 encrypted proof archiving, and bilingual (English / தமிழ்) voice confirmation.**

[![Flutter](https://img.shields.io/badge/Flutter-%3E%3D3.38.0-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-%5E3.10.0-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev)
[![Android](https://img.shields.io/badge/Android-API%2024%2B-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://developer.android.com)
[![SQLite](https://img.shields.io/badge/Offline%20DB-SQLite%20(13%20Tables)-003B57?style=for-the-badge&logo=sqlite&logoColor=white)](https://www.sqlite.org)
[![Security](https://img.shields.io/badge/Vault-AES--256--CBC%20%2B%20Biometric-6A1B9A?style=for-the-badge)](#security-encryption--rbac-governance)
[![Bilingual](https://img.shields.io/badge/UI%20%26%20Voice-English%20%7C%20%E0%AE%A4%E0%AE%AE%E0%AE%BF%E0%AE%B4%E0%AF%8D-FF6F00?style=for-the-badge)](#bilingual-ui-localization--voice-confirmation)

[Overview](#overview) • [Visual Workflows](#visual-end-to-end-workflows) • [Architecture](#system-architecture) • [OCR Pipeline](#booklet--table-ocr-pipeline) • [CBCS Engine](#cbcs-grading-moderation--grace-engine) • [Database Schema](#offline-sqlite-database-schema) • [Project Structure](#project-structure) • [Setup & Tests](#getting-started)

</div>

---

## Overview

**Smart Mark Scan** (`smart_mark_scan`) automates university and college examination mark entry directly from physical **answer booklets** and **tabular mark sheets** into institutional `.xlsx` Excel workbooks—with **zero internet dependency** inside valuation halls.

### Why Smart Mark Scan?

| Examination Hall Challenge | Smart Mark Scan Solution |
| :--- | :--- |
| **Manual Excel transcription errors** | Scans marks from booklets, tables, or single cells and writes directly into the matched **Register Number** row in `.xlsx` with a full **Undo / Redo** stack. |
| **Ambiguous handwritten digits** | Flags low-confidence characters (`< 0.78`) such as `7`/`1`, `5`/`S`, `8`/`B`, `0`/`O`, `2`/`Z` in red and learns per-staff corrections in SQLite (`handwriting_corrections`). |
| **Booklet totaling & high-risk mistakes** | Cross-checks question-wise mark sums against written totals and supports **two-pass Dual-Entry verification** for high-risk subjects. |
| **Dark halls, glare & tilted camera shots** | Runs a background `Isolate.run` CV pipeline (`ImageProcessingService`) for auto-deskew (`±15°`), low-light/gamma correction, `3x3` blur sharpening, and ROI cropping. |
| **Zero connectivity in exam halls** | Pre-bundles ML Kit OCR & Barcode models offline (`AndroidManifest.xml`), disables runtime font fetching, and stores everything locally in `smart_mark_scan.db`. |
| **Institutional accountability & privacy** | Enforces Role-Based Access Control (`Staff`, `HOD`, `Exam Cell`), Biometric + SHA-256 PIN lock, **AES-256-CBC** `.jpg.enc` proof archiving, and full edit audit trails. |

---

## Visual End-to-End Workflows

### 1. Five-Stage Offline Processing Pipeline

![Smart Mark Scan End-to-End Processing Pipeline](docs/images/workflow_diagram.jpg)

### 2. Mobile User Flow (Login → Camera → Voice Verify → Analytics & Export)

![Smart Mark Scan Mobile User Flow](docs/images/ui_flow_showcase.jpg)

---

## User Journey & Screen Navigation Flow

The app launches offline (`GoogleFonts.config.allowRuntimeFetching = false` in [main.dart](lib/main.dart)), initializes Material 3 light/dark themes ([app_theme.dart](lib/core/theme/app_theme.dart)), and routes users through the following flow:

```mermaid
flowchart LR
    Splash["SplashOnboardingScreen\nLanguage Picker (EN / தமிழ்)\n3-Slide Walkthrough"] --> Login["LoginScreen\nRole: Staff / HOD / Exam Cell\nBiometric or SHA-256 PIN"]
    Login --> Shell["MainShell\n5-Tab NavigationBar"]

    Shell --> Home["Tab 1: HomeScreen\nStart Scan CTA, Quick Modes\nPending Rings & Notifications"]
    Shell --> Scan["Tab 2: ScanScreen\nCameraX, Flash, Dark Hall\nAuto-Capture, Gallery, Sample"]
    Shell --> Files["Tab 3: FilesScreen\nSmart Search, Decrypted Proofs\nSessions & Excel Inspector"]
    Shell --> Reports["Tab 4: ReportsScreen\nKPI Grid, Charts, SGPA/CGPA\nPDF / CSV / Excel Share"]
    Shell --> Profile["Tab 5: ProfileSettingsScreen\nEN/TA Toggle, Theme, AES Lock\nAudit Log, Grace Rules, Sync"]

    Home -->|"Quick Mode / Setup"| Setup["SetupScreen\nPick .xlsx or Sample Sheet\nColumn Mapping & Templates"]
    Setup -->|"Launch Scanner"| Scan

    Scan -->|"Booklet / Single Mode"| Sheet["ResultBottomSheet\nRed Low-Conf Digit Highlights\nAB/MP/WH, EN/TA Voice, Save"]
    Scan -->|"Table Mode"| TableEd["TableEditorScreen\nDraggable Row/Col Dividers\nMulti-Page Append & Batch Save"]

    Sheet -->|"Persist & Write"| Files
    TableEd -->|"Batch Write .xlsx"| Files
```

---

## System Architecture

Smart Mark Scan separates **Core UI Tokens**, **Domain Business Logic**, **Data Persistence / Platform Services**, and **Riverpod Presentation State**:

```mermaid
flowchart TB
    subgraph Presentation["Presentation Layer (lib/presentation & lib/core)"]
        Screens["10 Screens & Sheets\n(Splash, Login, Home, Setup, Scan,\nResultSheet, TableEditor, Files, Reports, Profile)"]
        Providers["Riverpod Providers & Notifiers\n(authProvider, workspaceProvider, localeProvider, themeModeProvider)"]
        CoreUI["Material 3 Theme & Reusable Widgets\n(AppTheme, SmartCard, ProgressRing, StatusPill, ShimmerLoader)"]
        L10n["Bilingual Localization\n(English 'en' & Tamil 'ta')"]
    end

    subgraph Domain["Domain Layer (Pure Dart — lib/domain)"]
        Entities["Entities\n(Academic, Scanning, Templates,\nGovernance, Reports, User/RBAC)"]
        Contracts["Repository Contracts\n(LocalStorageRepository, AuthRepository)"]
        ValEngine["ValidationEngine\n(OCR Cleanup, Bounds, Duplicate,\nTotal Sum & Dual-Entry Checks)"]
        ResEngine["ResultEngine\n(Moderation, Grace Marks, CBCS Grade,\nSGPA/CGPA, Class Analytics)"]
        Hooks["Future Scope Hooks\n(ObjectiveAutoGraderHook, PerformancePredictorHook,\nMultiInstitutionAdapter)"]
    end

    subgraph Data["Data Layer (lib/data)"]
        SQLite["LocalDatabase & SqliteStorageRepository\n(smart_mark_scan.db — 13 Tables + Demo Seed)"]
        CV["ImageProcessingService & TableDetectorService\n(Isolate.run Deskew, Enhance, Grid Projection)"]
        OCR["OcrService\n(ML Kit TextRecognizer, DocumentScanner, BarcodeScanner)"]
        Excel["ExcelService\n(.xlsx Auto-Map, Row Match, Undo/Redo, CSV Export)"]
        PDF["PdfReportService\n(Official A4 Mark Statements & Print Layout)"]
        Sec["AuthSecurityService\n(AES-256-CBC, FlutterSecureStorage, Biometrics, PIN)"]
        TTS["TtsVoiceService & PermissionService\n(en-IN / ta-IN Voice & Runtime Permissions)"]
        Sync["SyncBackupRepository\n(AES-256 .smsbackup.enc Staging Queue)"]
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
    SQLite -.->|implements| Contracts
    Sec -.->|implements| Contracts
    CV --> Sec
    OCR --> ValEngine
    Sync --> Sec
    Sync --> Contracts
```

---

## Booklet & Table OCR Pipeline

Every capture runs image enhancement and grid detection inside background Dart isolates (`Isolate.run`) so the CameraX preview remains responsive, followed by ML Kit recognition, validation, voice readback, Excel row writing, and AES-256 encrypted proof archival:

```mermaid
sequenceDiagram
    autonumber
    actor Staff as Staff / Examiner
    participant UI as ScanScreen
    participant CV as ImageProcessingService (Isolate)
    participant ML as OcrService (ML Kit)
    participant Val as ValidationEngine
    participant Sheet as ResultBottomSheet
    participant TTS as TtsVoiceService
    participant XLS as ExcelService
    participant Sec as AuthSecurityService
    participant DB as SqliteStorageRepository

    Staff->>UI: Capture Booklet / Table (or Sample / Gallery)
    UI->>CV: processForOcr(bytes, selectedArea, autoFixLowLight, autoDeskew)
    CV-->>UI: ProcessedScanImage (enhanced, cropped ROI, quality metrics)

    alt ScanMode == table
        UI->>ML: TableDetectorService.detectTableGrid(enhancedBytes)
        ML-->>UI: DetectedTableGrid (rowDividers, colDividers, cells)
        UI->>Staff: Open TableEditorScreen (multi-page append & batch .xlsx write)
    else ScanMode == booklet or singleValue
        UI->>ML: recognizeFromBytes(croppedBytes, valueType, handwritingCorrections)
        ML-->>UI: OcrRecognitionResult (filteredValue, regNo, barcode, digitConfidences)
        UI->>Val: isDuplicateBooklet & validateValue(...)
        Val-->>UI: ValidationOutcome (normalizedValue, issues)
        UI->>Sheet: Open ResultBottomSheet (red highlights on digits < 0.78)
        Sheet->>TTS: speakConfirmation(regNo, value, 'en' or 'ta')
        Staff->>Sheet: Verify / Edit / Mark AB-MP-WH & Tap Confirm
        Sheet->>Sec: encryptBytes(croppedBytes) -> .jpg.enc
        Sheet->>XLS: writeCellByRegisterNumber(xlsxPath, regNo, col, value)
        Sheet->>DB: saveScanResult + addAuditEntry + recordHandwritingCorrection
    end
```

---

## CBCS Grading, Moderation & Grace Engine

`ResultEngine` ([result_engine.dart](lib/domain/services/result_engine.dart)) evaluates semester marks purely deterministically using configurable institutional `GraceRule` settings:

```mermaid
flowchart TD
    Start["Input: Student, Subjects, Raw Marks,\nAbsent Set, GraceRule, Prior SGPAs"] --> Absent{"Subject in\nAbsent Set?"}
    Absent -- Yes --> Zero["Mark = 0.0, Grade = RA (0 pts)\nAdd to Arrear List"]
    Absent -- No --> Mod["Apply Moderation Boost\nmoderated = clamp(raw + maxMarks * boost%, 0..maxMarks)"]

    Mod --> StrictGate{"applyOnlyIfPassingAllSubjects\nenabled?"}
    StrictGate -- Yes --> CheckAll{"Can remaining semester grace\nclear ALL failing subjects?"}
    CheckAll -- No --> NoGrace["Skip Grace Allocation"]
    CheckAll -- Yes --> Alloc["Allocate Grace up to\nmaxGracePerSubject & remainingSemesterGrace"]
    StrictGate -- No --> Alloc

    NoGrace --> Grade["Compute Percentage -> 10-Point CBCS Grade"]
    Alloc --> Grade
    Zero --> Sum["Accumulate Weighted Grade Points & Credits"]
    Grade --> Sum

    Sum --> Out["Compute SGPA = Σ(point × credits) / Σ(credits)\nCompute CGPA across priorSemesterSgpas + current SGPA\nReturn StudentResultSummary"]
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

`LocalDatabase` ([local_database.dart](lib/data/datasources/local_database.dart)) manages `smart_mark_scan.db` across **13 tables** and automatically seeds sample academic data (`CS301`, `CS302`, `CS303`, `MA301`, 8 students `24CS001`–`24CS008`, demo session `SES-DEMO-01`, grace rule, template, audit log, and notification) on first launch:

```mermaid
erDiagram
    SUBJECTS ||--o{ SCAN_SESSIONS : "tracks"
    EXAMS ||--o{ SCAN_SESSIONS : "schedules"
    SCAN_SESSIONS ||--o{ SCAN_RESULTS : "contains"
    SCAN_SESSIONS ||--o{ AUDIT_ENTRIES : "logs"
    STUDENTS ||--o{ SCAN_RESULTS : "matched by register_number"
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

## Core Feature Details

### Typed Column Validation (`ColumnValueType`)
Handled by `ValidationEngine` ([validation_engine.dart](lib/domain/services/validation_engine.dart)):

| `ColumnValueType` | Normalization & OCR Cleanup | Validation Rules |
| :--- | :--- | :--- |
| **`number`** | Maps `O/o → 0`, `l/I → 1`, `S → 5`, `B → 8`; keeps single decimal | Enforces `minMarks..maxMarks` or allows `AB`, `MP`, `WH` |
| **`registerNo`** | Strips whitespace & uppercases (e.g., `24cs 001 → 24CS001`) | Verifies student list membership & detects duplicate scans |
| **`date`** | Converts `DD/MM/YYYY`, `DD.MM.YYYY`, `YYYY-MM-DD` → `DD-MM-YYYY` | Validates real calendar month/day bounds |
| **`attendance`** | Uppercases input | Accepts `P` (Present) or `AB` (Absent) |
| **`grade`** | Strips spaces & uppercases | Restricts to `O`, `A+`, `A`, `B`, `C`, `RA` |
| **`text`** | Collapses repeated whitespace | Applies configurable uppercase transformation |

### Security, Encryption & RBAC Governance
- **AES-256-CBC Encryption (`AuthSecurityService`)**: Generates a 256-bit key persisted in `FlutterSecureStorage`, prepends a fresh 16-byte random IV to every payload, and encrypts both cropped proof images (`.jpg.enc`) and staged cloud backups (`.smsbackup.enc`).
- **Biometric & PIN Lock**: Uses `local_auth` fingerprint/device biometrics and salted `SHA-256` PIN hashing (default demo PIN `1234` until customized).
- **Role-Based Permissions (`Role` & `RolePermissions`)**:

| Role | Scan & Edit Own Marks | View Audit Log | Approve Results | Configure Grace Rules | Export Official PDF | Revaluation |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Staff (`ஆசிரியர்`)** | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **HOD (`துறைத் தலைவர்`)** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Exam Cell (`தேர்வுப் பிரிவு`)** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |

### Bilingual UI, Localization & Voice Confirmation
- **UI Languages (`AppLocalizations`)**: Instant live toggle between **English (`en`)** and **Tamil (`ta`)** across navigation tabs, onboarding, login, scan controls, files search, reports, and profile settings.
- **Voice Readback (`TtsVoiceService`)**: Speaks confirmed values hands-free via `flutter_tts`:
  - `en-IN`: *"Register 24CS001, mark 86"*
  - `ta-IN`: *"பதிவு எண் 24CS001, மதிப்பெண் 86"*

### Excel, CSV, PDF & Modular Future Hooks
- **Excel Automation (`ExcelService`)**: Auto-maps college `.xlsx` headers, creates sample workbooks (`CS301_EndSem_Marks.xlsx`), writes single or batch table rows by Register Number, maintains an **Undo / Redo** stack (`ExcelUndoEntry`), and exports RFC-4180 CSVs.
- **Official PDF Statements (`PdfReportService`)**: Generates A4 mark statements with institution header, KPI summary strip, mark table, and signature lines for **Staff**, **HOD**, and **Controller of Examinations**.
- **Future Scope Hooks (`future_hooks.dart`)**: Interfaces ready for OMR auto-grading (`ObjectiveAutoGraderHook`), ML cohort arrear-risk prediction (`PerformancePredictorHook` + `HeuristicPerformancePredictor`), and multi-college tenancy (`MultiInstitutionAdapter`).

---

## Tech Stack

| Layer | Packages & Libraries |
| :--- | :--- |
| **Framework & State** | Flutter (`>=3.38.0`), Dart (`^3.10.0`), `flutter_riverpod`, `flutter_localizations`, `intl` |
| **Vision, Camera & OCR** | `google_mlkit_text_recognition`, `google_mlkit_document_scanner`, `google_mlkit_barcode_scanning`, `opencv_dart`, `camera`, `image_picker`, `image` |
| **Excel, CSV & PDF** | `excel`, `csv`, `pdf`, `printing`, `file_picker`, `share_plus` |
| **Database & Security** | `sqflite`, `sqflite_common_ffi`, `path_provider`, `encrypt`, `crypto`, `flutter_secure_storage`, `local_auth`, `permission_handler` |
| **UI, Charts & Voice** | `fl_chart`, `google_fonts`, `flutter_tts`, `uuid` |

---

## Project Structure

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

---

## Contributing

Contributions for institutional Excel adapters, OMR/ML extensions (`future_hooks.dart`), and cloud OAuth storage providers (`CloudBackupProvider`) are welcome!

1. Fork the repository and create a feature branch (`git checkout -b feat/your-feature`)
2. Run `flutter analyze` and `flutter test` before committing
3. Open a Pull Request describing your changes and test coverage
