# Contributing

Start with the [architecture guide](docs/architecture.md) and [device setup](docs/device-setup.md). Keep a change focused on one behavior. For a bug, describe the input, observed result and expected result. Identify the iPhone simulator, hosted dashboard or real vehicle as the test environment.

## Local checks

Run the portable checks with Python 3.10+ and Node.js 20+ from the repository root. They use standard libraries.

```sh
python3 -B -m unittest discover -s Tests -p 'test_*.py'
node --test Tests/browser-audio.test.cjs Tests/car-video-focus.test.cjs
```

On macOS with Swift 5.9 or newer, `swift test` tests the reusable core through its public API. Run `bash scripts/check-models.sh` with the Xcode command-line tools for the larger model checks. These include an M3U fixture with 100,001 channels and verification of the first, middle and last entries.

## Test the dashboard

Use a Mac with Xcode 27, a compatible iOS 27 Simulator runtime, Python 3 and XcodeGen.

```sh
bash scripts/generate-project.sh --simulator-tests browser
python3 -B scripts/simulator-smoke.py --trial window --xcode-image 27.1 --runtime-version 27.1
python3 -B scripts/verify-ipa.py --category browser --simulator build/simulator
```

Select your installed Xcode and runtime versions if they differ. The smoke runner creates the long video fixture before building. For a single test in Xcode, generate it first with `xcrun swift scripts/make-fullscreen-fixture.swift Resources/silent-h264.mp4 TestResources/ParkedVideoFixture/fullscreen-long.mp4`. Choose the `CarPlayVideoPreview` scheme for the test targets.

Audio handoff tests need a working audio output. The optional live website check is disabled by default. Its result depends on the network and service availability. Keep logs and local screenshots under the ignored `build/` directory.

## Before opening a pull request

- Add a regression test. For a new dashboard test in a tracked suite, update the test names in [simulator-smoke.py](scripts/simulator-smoke.py).
- Use synthetic or authorized sample inputs. Include no real provider URL, account, device log or signing information. Read [SECURITY.md](SECURITY.md).
- Keep localization keys in sync across the seven languages. Check the smallest dashboard layout and a narrow iPhone.
- Include concise test results and list anything you could not run. For interface changes, attach a screenshot made with sample content.
- Stage only the intended changes and run `python3 -B scripts/check-tree.py` to inspect the Git index.
