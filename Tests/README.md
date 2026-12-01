# Tests

The test suites are separated by purpose:

- DirStatCoreTests contains unit tests run by XCTest.
- RegressionChecks contains filesystem and large-tree integration fixtures.
- Safety contains the native Trash safety harness, which is compiled separately because it exercises the macOS application-side Trash implementation.

Run the checks on macOS with the Xcode toolchain:

~~~
swift test --disable-sandbox
swift run --disable-sandbox RegressionChecks
bash Tests/Safety/run-trash-safety.sh
~~~

The Intel CI jobs also build the application for x86_64, verify the app bundle, and run RuntimeProbe against a real temporary directory. This deliberately tests the production scanner without relying on a visible desktop session.
