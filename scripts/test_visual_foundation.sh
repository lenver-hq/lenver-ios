#!/usr/bin/env bash
# Run one focal UI case on an explicitly selected disposable simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 3 ]]; then
    echo "Usage: $0 <simulator-udid> <light|dark|voiceover|i1b> <new-evidence-directory>" >&2
    exit 2
fi

device=$1
mode=$2
evidence=$3
case "$mode" in
    light|dark) test_case=testHistoryFiltersChangeResultsAgainstLoopbackAPI ;;
    voiceover) test_case=testVoiceOverReadsHomeBalanceAndHistoryRow ;;
    i1b) test_case=testI1BRegistersAndRecoversCommittedSendAcrossRelaunchOverHTTPS ;;
    *) echo "Unknown case: $mode" >&2; exit 2 ;;
esac
mkdir "$evidence"
derived_data=${LENVER_TEST_DERIVED_DATA:-"$evidence/DerivedData"}
fixture_pid=''
cleanup() {
    if [[ -n "$fixture_pid" ]]; then kill "$fixture_pid" 2>/dev/null || true; fi
}
trap cleanup EXIT

xcrun simctl bootstatus "$device" -b >"$evidence/boot.log" 2>&1
if [[ "$mode" == light || "$mode" == dark ]]; then
    xcrun simctl ui "$device" appearance "$mode"
    appearance=$(xcrun simctl ui "$device" appearance)
    printf '%s\n' "$appearance" >"$evidence/appearance-before.txt"
    [[ "$appearance" == "$mode" ]]
fi

if [[ "$mode" == i1b ]]; then
    # The dedicated test proxy and disposable SQL data are provisioned separately.
    curl --silent --show-error --insecure --connect-timeout 3 --max-time 5 \
        --output /dev/null https://localhost:55443/
    export TEST_RUNNER_FINTECH_I1B_HTTPS_TEST=1
else
    export LENVER_HISTORY_FIXTURE_DAY
    LENVER_HISTORY_FIXTURE_DAY=$(TZ=America/Sao_Paulo date +%F)
    export TEST_RUNNER_LENVER_HISTORY_FIXTURE_DAY="$LENVER_HISTORY_FIXTURE_DAY"
    printf '%s\n' "$LENVER_HISTORY_FIXTURE_DAY" >"$evidence/fixture-day.txt"
    python3 scripts/history_loopback_fixture.py "$evidence/port" >"$evidence/fixture.log" 2>&1 &
    fixture_pid=$!
    for ((attempt = 0; attempt < 50; attempt++)); do
        [[ -s "$evidence/port" ]] && break
        kill -0 "$fixture_pid"
        sleep 0.1
    done
    [[ -s "$evidence/port" ]]
    export TEST_RUNNER_LENVER_V234_TEST_PORT
    TEST_RUNNER_LENVER_V234_TEST_PORT=$(cat "$evidence/port")
    export TEST_RUNNER_LENVER_V234_TEST_EMAIL=financial-20261208@example.test
fi

status=0
xcodebuild test -project Lenver.xcodeproj -scheme Lenver -destination "id=$device" \
    -derivedDataPath "$derived_data" -parallel-testing-enabled NO \
    -resultBundlePath "$evidence/result.xcresult" \
    "-only-testing:LenverUITests/MvpAccountIntegrationTests/$test_case" \
    >"$evidence/xcodebuild.log" 2>&1 || status=$?
xcrun xcresulttool get test-results summary --path "$evidence/result.xcresult" >"$evidence/summary.json"
python3 - "$evidence/summary.json" "$test_case" <<'PYTHON'
import json
import sys

with open(sys.argv[1]) as source:
    results = json.load(source)
keys = ("totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures")
counts = tuple(results.get(key) for key in keys)
print(sys.argv[2], dict(zip(keys, counts)))
sys.exit(counts != (1, 1, 0, 0, 0))
PYTHON
if [[ "$mode" == light || "$mode" == dark ]]; then
    appearance=$(xcrun simctl ui "$device" appearance)
    printf '%s\n' "$appearance" >"$evidence/appearance-after.txt"
    [[ "$appearance" == "$mode" ]]
fi
exit "$status"
