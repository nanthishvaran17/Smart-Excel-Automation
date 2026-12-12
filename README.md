# Smart Mark Scan — Smart Excel Automation

> **Offline-first AI/OCR college answer-booklet & mark-sheet scanner with automated Excel population, CBCS result processing, audit governance, and AES-256 encrypted proof archiving.**

[![Flutter](https://img.shields.io/badge/Flutter-%3E%3D3.38.0-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-%5E3.10.0-0175C2?logo=dart&logoColor=white)](https://dartlang.com)
[![Platform](https://img.shields.io/badge/Platform-Android%20(API%2024%2B)-3DDC84?logo=android&logoColor=white)](https://developer.android.com)
[![Offline First](https://img.shields.io/badge/Architecture-Offline--First%20SQLite-003B57?logo=sqlite&logoColor=white)](https://www.sqlite.org)
[![Security](https://img.shields.io/badge/Encryption-AES--256--CBC%20%2B%20Biometric-6A1B9A)](https://pub.dev/packages/encrypt)
[![Languages](https://img.shields.io/badge/Voice%20Confirm-English%20%7C%20%E0%AE%A4%E0%AE%AE%E0%AE%BF%E0%AE%B4%E0%AF%8D-FF6F00)](#bilingual-voice-confirmation--accessibility)

---

## Overview

**Smart Mark Scan** (`smart_mark_scan`) eliminates manual mark-entry errors and repetitive spreadsheet typing in college and university examinations. Designed for **100% offline-first reliability** inside exam valuation halls, it captures handwritten marks from answer booklets and multi-row mark sheets using on-device Computer Vision and Google ML Kit OCR, validates every value against institutional rules, maps and writes marks directly into real `.xlsx` workbooks by Register Number, and preserves AES-256 encrypted image proofs with a full audit trail.

### Why Smart Mark Scan?

| Challenge in Exam Valuation | How Smart Mark Scan Solves It |
| :--- | :--- |
| **Manual Excel transcription errors** | Scans booklets, tables, or single cells and writes directly into matched Register Number rows in `.xlsx` with full **Undo/Redo** history. |
| **Unreadable or ambiguous handwriting** | Scores per-digit confidence, flags ambiguous digits (`7`/`1`, `5`/`S`, `8`/`B`, `0`/`O`, `2`/`Z`), and learns staff-specific OCR corrections in SQLite. |
| **Booklet totaling & dual-entry mistakes** | Automatically cross-checks question-wise mark sums against written totals and compares first-pass vs. second-pass scans for high-risk subjects. |
| **Poor lighting & tilted camera shots** | Runs an isolate-backed CV pipeline for auto-deskew (`±15°`), low-light/gamma enhancement, blur sharpening, and edge-projection cropping. |
| **No internet inside exam halls** | Bundles ML Kit OCR & Barcode models offline and persists all academic, scan, audit, and sync-queue data in local SQLite (`smart_mark_scan.db`). |
| **Accountability & data privacy** | Protects sessions with Biometric + SHA-256 PIN lock, AES-256-CBC encrypted `.jpg.enc` proofs, role-based access (`Staff`, `HOD`, `Exam Cell`), and tamper-evident audit logs. |

---

## End-to-End Architecture

Smart Mark Scan follows a clean **Domain / Data layered architecture** where business rules are pure Dart and isolated from platform plugins for testability and maintainability.

```mermaid
flowchart LR
    A[Camera / Gallery / ML Kit Doc Scanner] --> B[ImageProcessingService\nIsolate CV: Deskew, Enhance, Crop]
    B --> C[OcrService & TableDetectorService\nML Kit Text + Barcode/QR + Grid Projection]
    C --> D[ValidationEngine\nType Rules, Bounds, Duplicate & Total Checks]
    D --> E[TtsVoiceService\nEnglish en-IN & Tamil ta-IN Readback]
    D --> F[ExcelService\nRegister Row Match, .xlsx Write, Undo/Redo, CSV]
    D --> G[(LocalDatabase - SQLite\n13 Tables + Proof Paths)]
    G --> H[ResultEngine\nGrace Rules, Moderation, CBCS SGPA/CGPA, Analytics]
    H --> I[PdfReportService\nOfficial A4 Mark Statements & Signatures]
    G --> J[SyncBackupRepository\nAES-256 .smsbackup.enc Queue]
    K[AuthSecurityService\nAES-256-CBC, SHA-256 PIN, Biometrics, RBAC] -.-> B
    K -.-> J
```

---

## Core Capabilities

### 1. Multi-Mode Scanning & On-Device OCR
- **Three Scanning Modes (`ScanMode`)**:
  - **Booklet Mode**: Extracts register numbers, barcode/QR codes, question-wise marks, and total marks using reusable `AreaTemplate` regions (`NormalizedRect`).
  - **Table Mode**: Detects horizontal and vertical table grid lines in a background isolate (`TableDetectorService`), extracts multi-row mark matrices, and appends multi-page mark sheets continuously.
  - **Single Value Mode**: Fast targeted capture for individual cell updates.
- **Typed Column Validation (`ColumnValueType`)**:
  - `number` (marks with configurable `minNumeric` / `maxNumeric`, plus `AB` / `MP` / `WH` special statuses)
  - `registerNo` (normalized pattern matching e.g. `24CS001`, list membership & duplicate detection)
  - `date` (auto-normalizes `DD/MM/YYYY`, `DD.MM.YYYY`, `YYYY-MM-DD` to `DD-MM-YYYY` with calendar bounds check)
  - `attendance` (`P` / `AB`)
  - `grade` (`O`, `A+`, `A`, `B`, `C`, `RA`)
  - `text` (whitespace cleanup & optional uppercase normalization)
- **Staff Handwriting Personalization**: Stores `raw_ocr -> corrected_value` mappings per staff member in SQLite (`handwriting_corrections`) so repeated OCR quirks are auto-corrected on future scans.

### 2. Isolate-Backed Computer Vision Pipeline
Implemented in `ImageProcessingService` using `Isolate.run` so camera previews stay responsive:
- Estimates **brightness**, **sharpness**, and **skew angle** before enhancement.
- Auto-rotates tilted captures (`0.6°` to `15°` deskew).
- Enhances low-light / shadowed pages via brightness, contrast, and gamma adjustment.
- Applies a `3x3` unsharp convolution filter when sharpness falls below threshold.
- Detects document boundaries via edge-energy projection and crops the exact template ROI (`NormalizedRect`).
- Includes a synthetic booklet image generator (`generateSampleBookletImage`) for offline/emulator verification.

### 3. Automated Excel & CSV Integration
Implemented in `ExcelService` on top of `excel` and `csv`:
- **Auto-Header Mapping**: Inspects `.xlsx` workbooks (`ExcelWorkbookPreview`) and automatically maps headers (`Register No`, `Student Name`, `Mark/Score/Total`, `Grade`, `Date`, `Attendance`) to `ColumnRule` definitions.
- **Register-Number Row Matching**: Matches scanned Register Numbers case-insensitively to existing workbook rows (or appends cleanly when missing).
- **Single-Cell & Batch Table Writes**: Supports both booklet-by-booklet updates and one-shot Table Mode batch writes.
- **Full Undo / Redo Stack**: Tracks previous and new cell values (`ExcelUndoEntry`) for instant rollback.
- **Sample Workbook Generator & RFC-4180 CSV Export**: Generates a ready-to-use `CS301_EndSem_Marks.xlsx` workbook and exports audited CSV summaries.

### 4. CBCS Result Processing, Grace Rules & Analytics
Implemented as pure business logic in `ResultEngine`:
- **10-Point CBCS Grading**: Converts percentages to grade letters and points (`O`: 10, `A+`: 9, `A`: 8, `B`: 7, `C`: 6/5, `RA`: 0).
- **Moderation & Grace Mark Allocation (`GraceRule`)**:
  - Applies institutional moderation boost percentages.
  - Allocates grace marks up to `maxGracePerSubject` and `maxTotalGracePerSemester`, with optional `applyOnlyIfPassingAllSubjects` enforcement.
- **SGPA / CGPA & Arrears**: Computes credit-weighted SGPA, cumulative CGPA across prior semesters, and arrear subject lists (`StudentResultSummary`).
- **Class Analytics (`ClassAnalytics`)**: Tracks appeared, absent (`AB`), malpractice (`MP`), withheld (`WH`), pass/fail counts, pass percentage, class average, topper details, grade distribution, and 5 score buckets (`0-20` through `81-100`).

### 5. Official PDF Mark Statements
Implemented in `PdfReportService`:
- Builds print-ready **A4 multi-page official mark statements** with institution header, subject/exam metadata, class analytics summary strip, tabular student marks with status & OCR confidence, and signature blocks for **Staff**, **Head of Department (HOD)**, and **Controller of Examinations**.
- Saves PDFs to local `exports/` storage and integrates with system print/preview via `printing`.

### 6. Security, Governance & Role-Based Access Control
- **Role-Based Permissions (`Role` & `RolePermissions`)**:
  - **Staff (`ஆசிரியர்`)**: Scan booklets/tables, edit own marks, view audit logs.
  - **HOD (`துறைத் தலைவர்`)**: All Staff permissions + approve results, configure grace rules, export official PDFs, perform revaluation.
  - **Exam Cell (`தேர்வுப் பிரிவு`)**: Full institutional scanning, approval, grace configuration, PDF export, and revaluation privileges.
- **Encryption & Device Lock (`AuthSecurityService`)**:
  - Generates and stores a persistent **256-bit AES key** inside `FlutterSecureStorage`.
  - Encrypts cropped proof images (`.jpg.enc`) and cloud backup archives (`.smsbackup.enc`) using **AES-256-CBC** with a fresh random 16-byte IV per payload.
  - Supports **Biometric authentication** (`local_auth`) and salted **SHA-256 PIN** verification (default demo PIN `1234` until customized).
- **Governance & Dual Entry**:
  - Immutable `AuditEntry` records logging old value, new value, actor, role, reason, and timestamp.
  - `RevaluationRecord` tracking mark deltas and reviewers.
  - `ValidationEngine.detectDualEntryMismatches` for two-pass verification on high-risk subjects (`isHighRisk`).

### 7. Bilingual UI, Localization & Voice Accessibility
- **English (`en`) & Tamil (`ta`) UI (`AppLocalizations`)**: Complete bilingual labels across onboarding, role login, scanning controls, files/proof search, analytics reports, and profile settings.
- **Material 3 Theme & Design Tokens (`AppTheme`)**: Light & dark themes using `Royal Trust Blue` (`#1D4ED8`) and `Verification Emerald` (`#10B981`), `GoogleFonts` (`Poppins` + `Inter`), `SmartCard`, animated `ProgressRing`, `StatusPill`, `EmptyStateView`, and `ShimmerLoader`.
- **Voice Confirmation (`TtsVoiceService`)**: Reads scanned Register Number and Mark aloud via `flutter_tts` for eyes-free verification in:
  - **English (`en-IN`)**: *"Register 24CS001, mark 86"*
  - **Tamil (`ta-IN`)**: *"பதிவு எண் 24CS001, மதிப்பெண் 86"*

### 8. Offline-First Persistence & Encrypted Cloud Sync Queue
- **SQLite Schema (`LocalDatabase` — `smart_mark_scan.db`)** with **13 relational & JSON-backed tables**:
  `subjects`, `exams`, `students`, `scan_sessions`, `scan_results`, `area_templates`, `table_templates`, `audit_entries`, `revaluation_records`, `grace_rules`, `handwriting_corrections`, `notifications`, `sync_queue`.
- **Automatic Demo Seeding (`SqliteStorageRepository`)**: Seeds sample subjects (`CS301`, `CS302`, `CS303`, `MA301`), exams, 8 sample students (`24CS001`–`24CS008`), grace rule, template, scan session, results, audit entry, and notification on first launch.
- **Sync Coordinator (`SyncBackupRepository`)**: Queues items and exports AES-256 encrypted JSON backup archives targeting `googleDrive`, `oneDrive`, or `localBundle` adapters via `CloudBackupProvider`.

### 9. Modular Future Extension Hooks
Defined in `lib/domain/services/future_hooks.dart` for upcoming institutional AI & multi-campus capabilities:
- `ObjectiveAutoGraderHook`: OMR / MCQ bubble detection and negative-marking scoring.
- `PerformancePredictorHook` & `HeuristicPerformancePredictor`: Cohort arrear-risk prediction (`High Arrear Risk`, `Moderate Risk`, `On Track`) with actionable recommendations.
- `MultiInstitutionAdapter`: Multi-college tenancy switching.

---

## Tech Stack

| Category | Packages & Tools |
| :--- | :--- |
| **Framework** | Flutter (`>=3.38.0`), Dart (`^3.10.0`), `flutter_localizations`, `intl` |
| **State Management** | `flutter_riverpod` |
| **Local Database & Files** | `sqflite`, `sqflite_common_ffi`, `path`, `path_provider`, `file_picker`, `share_plus` |
| **On-Device ML & Vision** | `google_mlkit_text_recognition`, `google_mlkit_document_scanner`, `google_mlkit_barcode_scanning`, `opencv_dart`, `image`, `camera`, `image_picker` |
| **Excel, CSV & PDF** | `excel`, `csv`, `pdf`, `printing` |
| **Security & Auth** | `encrypt`, `crypto`, `flutter_secure_storage`, `local_auth`, `permission_handler` |
| **Voice, Charts & UI** | `flutter_tts`, `fl_chart`, `google_fonts`, `uuid` |

---

## Project Structure

```text
Smart Excel/
├── android/
│   ├── app/
│   │   ├── build.gradle.kts               # com.smartmarkscan.app, minSdk 24, Java 17
│   │   └── src/main/
│   │       ├── AndroidManifest.xml        # Camera, Storage/Media, Biometric, ML Kit offline deps
│   │       └── kotlin/com/smartmarkscan/app/MainActivity.kt
│   ├── build.gradle.kts
│   ├── gradle.properties
│   └── settings.gradle.kts
├── assets/
├── lib/
│   ├── core/
│   │   ├── theme/
│   │   │   └── app_theme.dart             # Material 3 light/dark tokens, Poppins/Inter typography
│   │   └── widgets/
│   │       ├── common_cards.dart          # SmartCard, animated ProgressRing, StatusPill
│   │       ├── empty_state_view.dart      # Actionable empty & permission states
│   │       └── shimmer_loader.dart        # 60fps skeleton shimmer loader
│   ├── domain/
│   │   ├── entities/
│   │   │   ├── academic.dart              # InstitutionConfig, Subject, Exam, Student, Booklet
│   │   │   ├── governance.dart            # AuditEntry, RevaluationRecord, GraceRule, DualEntryMismatch
│   │   │   ├── reports.dart               # ClassAnalytics, StudentResultSummary, AppNotification, SyncQueueItem
│   │   │   ├── scanning.dart              # ScanMode, ColumnValueType, MarkSpecialStatus, ScanSession, ScanResult
│   │   │   ├── templates.dart             # ColumnRule, ExcelMapping, AreaTemplate, TableTemplate
│   │   │   └── user.dart                  # Role (English & Tamil), RolePermissions, User
│   │   ├── repositories/
│   │   │   └── repositories.dart          # LocalStorageRepository & AuthRepository contracts
│   │   └── services/
│   │       ├── future_hooks.dart          # OMR grading, performance predictor, multi-institution hooks
│   │       ├── result_engine.dart         # CBCS grading, grace/moderation, SGPA/CGPA, class analytics
│   │       └── validation_engine.dart     # OCR cleanup, type validation, duplicate & dual-entry checks
│   ├── data/
│   │   ├── datasources/
│   │   │   └── local_database.dart        # SQLite schema (13 tables)
│   │   ├── repositories/
│   │   │   ├── local_storage_repository.dart  # SqliteStorageRepository + initial demo seeding
│   │   │   └── sync_backup_repository.dart    # Encrypted cloud staging & sync queue coordinator
│   │   └── services/
│   │       ├── auth_security_service.dart     # AES-256-CBC, SHA-256 PIN, local_auth, RBAC login
│   │       ├── excel_service.dart             # .xlsx read/write, auto-mapping, undo/redo, CSV export
│   │       ├── image_processing_service.dart  # Isolate CV pipeline + encrypted proof storage
│   │       ├── ocr_service.dart               # ML Kit OCR, Document Scanner, Barcode/QR, digit confidence
│   │       ├── pdf_report_service.dart        # Official A4 mark statement PDFs & printing
│   │       ├── permission_service.dart        # Camera & storage runtime permissions
│   │       ├── table_detector_service.dart    # Isolate grid projection detector + multi-page merge
│   │       └── tts_voice_service.dart         # English (en-IN) & Tamil (ta-IN) voice confirmation
│   └── presentation/
│       ├── l10n/
│       │   └── app_localizations.dart     # English ('en') & Tamil ('ta') translations
│       ├── providers/
│       │   └── app_providers.dart         # Riverpod providers & state notifiers
│       └── screens/
│           ├── splash_onboarding_screen.dart  # Language picker & onboarding walkthrough
│           ├── login_screen.dart              # Role selection, biometric & PIN unlock
│           ├── home_screen.dart               # Dashboard, quick scan modes & recent sessions
│           └── setup_screen.dart              # Excel picker, column mapping & templates
├── analysis_options.yaml
└── pubspec.yaml
```

---

## Getting Started

### Prerequisites
- **Flutter SDK**: `>= 3.38.0`
- **Dart SDK**: `^3.10.0`
- **Android Studio / SDK**: Android API `24` (Android 7.0) or higher (`minSdk = 24` required by `opencv_dart`, ML Kit Document Scanner, and CameraX), JDK `17`

### Installation

1. **Clone the repository**
   ```bash
   git clone https://github.com/nanthishvaran17/Smart-Excel-Automation.git
   cd Smart-Excel-Automation
   ```

2. **Install dependencies**
   ```bash
   flutter pub get
   ```

3. **Run static analysis**
   ```bash
   flutter analyze
   ```

4. **Build or run on an Android device** *(once the presentation/UI entry point `lib/main.dart` is connected)*
   ```bash
   flutter run
   ```

> **Note on Android Permissions & Offline ML Kit**:
> `AndroidManifest.xml` pre-configures `com.google.mlkit.vision.DEPENDENCIES` (`ocr,barcode`) for offline availability, along with `CAMERA`, `READ_MEDIA_IMAGES` / scoped storage, `USE_BIOMETRIC`, `USE_FINGERPRINT`, and `TTS_SERVICE` queries.

---

## Current Implementation Status

- [x] **Android Configuration**: Gradle Kotlin DSL setup, `minSdk 24`, offline ML Kit manifest metadata, and runtime permissions.
- [x] **Core Theme & Widgets**: Material 3 light/dark `AppTheme`, `SmartCard`, `ProgressRing`, `StatusPill`, `EmptyStateView`, and `ShimmerLoader`.
- [x] **Domain Layer**: Complete academic, scanning, template, governance, user/RBAC, and reporting entities, repository contracts, `ValidationEngine`, `ResultEngine`, and `future_hooks`.
- [x] **Data Layer**: SQLite database (`13` tables + demo seeding), AES-256 security & biometric auth, isolate-backed image enhancement & table grid detection, ML Kit OCR/Barcode service, `.xlsx`/CSV automation with undo/redo, official PDF generator, bilingual TTS, and encrypted sync staging.
- [x] **Localization & State Providers**: English/Tamil `AppLocalizations` and Riverpod providers (`app_providers.dart`).
- [ ] **Screens & App Entry (`lib/main.dart`)**: Onboarding, login, home, and setup screens implemented; remaining scanner/files/reports/profile screens, `main.dart`, and test suites in progress.

---

## Contributing

Contributions, institutional template adapters, OMR/ML extensions (`future_hooks.dart`), and cloud OAuth provider integrations (`CloudBackupProvider`) are welcome!

1. Fork the repository
2. Create a feature branch (`git checkout -b feat/your-feature`)
3. Run `flutter analyze` and tests before committing
4. Open a Pull Request describing your changes
