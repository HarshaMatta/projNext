# Next AI Output Validation Harness

The harness validates the shipping four-field AI proposal contract (`title`, `project`, `date`, `timeWindow`) without opening the UI.

Run the deterministic serializer/parser check:

```sh
xcodebuild test -project Next.xcodeproj -scheme Next -destination 'platform=macOS' -only-testing:NextTests/AIOutputValidationHarnessTests/testProductionSerializerRoundTripsFourFieldContract
```

Run Path A (five OpenAI BYOK runs for each Batch A/B prompt):

```sh
NEXT_QA_LIVE=1 OPENAI_API_KEY='...' xcodebuild test -project Next.xcodeproj -scheme Next -destination 'platform=macOS' -only-testing:NextTests/AIOutputValidationHarnessTests/testMacBYOKFiveRunHarness
```

Run Path B on an Apple-Intelligence-enabled iPhone or Mac:

```sh
NEXT_QA_APPLE_LIVE=1 xcodebuild test -project Next.xcodeproj -scheme Next -destination 'platform=macOS' -only-testing:NextTests/AIOutputValidationHarnessTests/testAppleFoundationModelsFiveRunHarness
```

Reports are atomically written and verified under the test host's temporary `NextQAHarness/reports/` directory (the path is printed by XCTest). This avoids attempting to write into a real vault or the repository from the sandboxed app-test process. Batch C and Batch D are intentionally deferred: they do not use the shipping four-field task-proposal contract.
