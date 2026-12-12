# Smart Mark Scan — Staff Quick User Guide

## 1. First Launch & Login (2 Taps)
1. Choose **English** or **தமிழ் (Tamil)** at the top of the onboarding screen.
2. Select your role: **Staff**, **HOD**, or **Exam Cell**.
3. Unlock with **Fingerprint** or your **4-digit PIN** (default demo PIN: `1234`, changeable in **Profile → Security**).

## 2. Set Up a Subject Sheet (3 Taps)
1. Tap **Start Scan** on Home.
2. Pick your college `.xlsx` workbook via **Browse .xlsx** (or tap **Sample Sheet** to test right away).
3. Choose **Mode** (`Booklet`, `Table`, or `Single Value`), **Subject**, **Exam**, and **Target Excel Column** (e.g., `Column C`).
4. Optionally tap **Save Current Setup as Template** so you never reconfigure this subject again.

## 3. Scan Booklets or Mark Tables
- **Booklet Mode:** Align the booklet inside the green frame, drag the amber **OCR Area** box over the total mark box, and tap **Capture** (or toggle **Auto**).
  - Use **Flash** or **Dark Hall** mode in low-light exam halls.
  - Tap **Test Sample** if you want to simulate an answer booklet scan without a camera target.
- **Confirm Result Sheet:**
  - Any uncertain digits (like `7` vs `1`) are highlighted in **red**.
  - Tap **Voice** to hear the register number and mark read aloud in English or Tamil.
  - Tap **AB**, **Malpractice**, or **Withheld** for one-tap special entries.
  - Tap **Confirm & Save** — the app writes directly to the matched student's Excel row and saves an AES-256 encrypted cropped proof image.
- **Table Mode:**
  - Drag the blue/green row and column divider lines to align cells.
  - Map `Col 1`, `Col 2`, `Col 3` to your Excel columns, tap any red cell to edit, tap **+ Add Next Page** for multi-page sheets, and tap **Save All Rows to Excel**.

## 4. Search, Reports & HOD Approval
- **Files Tab:** Search any student by name or register number (`24CS001`) to view their mark and decrypted proof image. Swipe left on an entry to undo/remove.
- **Reports Tab:** View class average, topper, pass/fail distribution chart, SGPA/CGPA, arrear list, add Revaluation records, export **Result PDF / CSV / Excel**, or tap **Notify HOD**.
