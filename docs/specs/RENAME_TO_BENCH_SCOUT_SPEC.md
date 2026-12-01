# Specification: Full Clean Rename — `Net-Bench` $\rightarrow$ `Bench-Scout` (Option 2)

> **Prerequisite:** Rename the GitHub repository in GitHub Settings (`Settings -> General -> Repository name`) from `Net-Bench` to `Bench-Scout`, and update the local git remote:
> ```bash
> git remote set-url origin git@github.com:Tom-McGuire/Bench-Scout.git
> ```

---

## 1. Naming Mapping

| Item | Old Value | New Value |
| :--- | :--- | :--- |
| **Display Name** | `Net Bench` / `NET-BENCH` | `Bench Scout` |
| **Top Bar Title** | `NET-BENCH` | `BENCH SCOUT` |
| **GitHub Repo** | `Tom-McGuire/Net-Bench` | `Tom-McGuire/Bench-Scout` |
| **Dart Package (`pubspec.yaml`)** | `net_bench` | `bench_scout` |
| **Executable / Binary Name** | `net_bench` | `bench_scout` |
| **App / Bundle ID** | `...net_bench` | `com.tommcguire.bench_scout` (match existing prefix) |
| **User Manual URL** | `.../Net-Bench/blob/main/USER_MANUAL.pdf` | `.../Bench-Scout/blob/main/USER_MANUAL.pdf` |

---

## 2. Implementation Checklist

1. **Dart Package & Imports**:
   - Update `name: bench_scout` in `pubspec.yaml` and update the description.
   - Replace all `package:net_bench/` imports across `lib/` and `test/` with `package:bench_scout/`.
   - Run `flutter pub get`.
2. **UI Branding & Documentation**:
   - Update `MaterialApp.title`, Top Control Bar title/subtitle, Demo Walkthrough copy, Help/About dialogs, and `USER_MANUAL.pdf` URL (`https://github.com/Tom-McGuire/Bench-Scout/blob/main/USER_MANUAL.pdf`).
   - Update `README.md` and `USER_MANUAL.pdf` (if already generated).
3. **Desktop Platform Packaging**:
   - **Linux**: `linux/CMakeLists.txt` (`BINARY_NAME`, `APPLICATION_ID`), `linux/my_application.cc` (window title), and any `.desktop` packaging scripts.
   - **Windows**: `windows/CMakeLists.txt`, `windows/runner/main.cpp` (window title), `windows/runner/Runner.rc` (`FileDescription`, `ProductName`, `InternalName`, `OriginalFilename`), and `windows/installer/*.iss` (Inno Setup app name, output filename, executable name).
   - **macOS**: `macos/Runner/Configs/AppInfo.xcconfig` (`PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER`).
4. **CI / Release Workflows**:
   - Update `.github/workflows/release.yml` (and `ci.yml` if applicable) so built Windows/Linux/macOS zip, `.deb`, and Inno Setup installer filenames use `bench_scout` / `Bench-Scout`.
5. **Verification**:
   - Search codebase for remaining `net_bench` / `Net Bench` / `NET-BENCH` strings.
   - Run `flutter analyze` and `flutter test` with zero errors.
