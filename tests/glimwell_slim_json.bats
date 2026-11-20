#!/usr/bin/env bats
# glimwell: `slim --list --json` and `slim --json --only FILE`, the interface
# the Glimwell app uses for Slim (lib/glimwell/slim_json.sh).
# The bash -c and Python scripts below expand in the child, not here; EXTRA is
# set per test, before the call that reads it.
# shellcheck disable=SC2016,SC2030,SC2031

load helpers/common

bats_require_minimum_version 1.5.0

setup_file() {
	mole_test_setup_home glimwell-slim-json
	FIXTURE_BIN_DIR="$(mktemp -d "${BATS_TEST_DIRNAME}/tmp-glimwell-slim-bin.XXXXXX")"
	export FIXTURE_BIN_DIR
	SLIM_HAVE_FAT_TOOLCHAIN=0
	if command -v clang > /dev/null 2>&1 && xcode-select -p > /dev/null 2>&1; then
		printf 'int main(void) { return 0; }\n' > "$FIXTURE_BIN_DIR/main.c"
		printf 'int mole_fixture(void) { return 1; }\n' > "$FIXTURE_BIN_DIR/lib.c"
		if clang -arch arm64 -arch x86_64 -o "$FIXTURE_BIN_DIR/fat-exe" "$FIXTURE_BIN_DIR/main.c" 2> /dev/null &&
			clang -dynamiclib -arch arm64 -arch x86_64 -o "$FIXTURE_BIN_DIR/fat.dylib" "$FIXTURE_BIN_DIR/lib.c" 2> /dev/null; then
			SLIM_HAVE_FAT_TOOLCHAIN=1
		fi
	fi
	export SLIM_HAVE_FAT_TOOLCHAIN
}

teardown_file() {
	if [[ "$FIXTURE_BIN_DIR" == "${BATS_TEST_DIRNAME}/tmp-glimwell-slim-bin."* ]]; then
		rm -rf "$FIXTURE_BIN_DIR" # SAFE: test-owned mktemp fixture directory
	fi
	mole_test_teardown_home
}

setup() {
	if [[ "$HOME" != "${BATS_TEST_DIRNAME}/tmp-"* ]]; then
		printf 'FATAL: HOME is not a test temp dir: %s\n' "$HOME" >&2
		return 1
	fi
	export TERM="xterm-256color"
	export MO_DEBUG=0
	export MO_NO_OPLOG=1
	APPS_ROOT="$BATS_TEST_TMPDIR/apps"
	TRASH_DIR="$BATS_TEST_TMPDIR/trash"
	mkdir -p "$APPS_ROOT" "$TRASH_DIR"
	EXTRA=""
	mole_test_fake_command spctl 'exit 0'
}

need_fat_toolchain() {
	[[ "$SLIM_HAVE_FAT_TOOLCHAIN" == "1" ]] || skip "needs clang and a developer directory"
}

# make_fixture_app NAME: a signed bundle whose main executable and Frameworks
# dylib are universal nested code.
make_fixture_app() {
	local name="$1" app="$APPS_ROOT/$1.app"
	mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
	cat > "$app/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>$name</string>
	<key>CFBundleIdentifier</key>
	<string>com.example.molefixture.$name</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
</dict>
</plist>
PLIST
	cp "$FIXTURE_BIN_DIR/fat-exe" "$app/Contents/MacOS/$name"
	cp "$FIXTURE_BIN_DIR/fat.dylib" "$app/Contents/Frameworks/libfixture.dylib"
	codesign -s - "$app/Contents/Frameworks/libfixture.dylib" > /dev/null 2>&1
	codesign -s - "$app" > /dev/null 2>&1
	printf '%s\n' "$app"
}

archs() {
	lipo -archs "$1/Contents/MacOS/$(basename "$1" .app)"
}

# slim_json ARGS...: bin/slim.sh's main with the signing team stood in. EXTRA
# holds shell code to run after the script is loaded. Stdout lands in $output,
# stderr in $stderr.
slim_json() {
	run --separate-stderr env HOME="$HOME" PATH="$PATH" MO_NO_OPLOG=1 MOLE_TEST_MODE=1 \
		MOLE_TEST_TRASH_DIR="$TRASH_DIR" MOLE_SLIM_TEST_APP_ROOTS="$APPS_ROOT" \
		MOLE_SLIM_TEST_HOST_ARM64="${HOST_ARM64:-1}" \
		MOLE_DELETE_LOG="$BATS_TEST_TMPDIR/deletions.log" EXTRA="$EXTRA" /bin/bash -c '
		source "$1"
		shift
		slim_signing_team() { echo ABCDE12345; }
		eval "$EXTRA"
		main "$@"
	' bash "$PROJECT_ROOT/bin/slim.sh" "$@"
}

# Every stdout line is JSON, the first is start and the only summary is last.
# Prints "TYPE key=value ..." per event for the test to match.
events() {
	printf '%s\n' "$output" | python3 -c '
import json, sys
events = [json.loads(line) for line in sys.stdin.read().splitlines() if line]
assert events, "no output"
assert events[0]["type"] == "start" and events[0]["version"] == 1, events[0]
assert events[-1]["type"] == "summary", events[-1]
assert sum(1 for e in events if e["type"] == "summary") == 1, "more than one summary"
for e in events:
    rest = " ".join(f"{k}={json.dumps(v)}" for k, v in e.items() if k != "type")
    print(e["type"], rest)
'
}

selection() {
	local file="$BATS_TEST_TMPDIR/selection" app
	: > "$file"
	for app in "$@"; do
		printf 'app:%s\n' "$app" >> "$file"
	done
	printf '%s\n' "$file"
}

@test "slim --json refuses a call that is neither a list nor a run of a selection" {
	local file
	file=$(selection "$APPS_ROOT/A.app")
	local -a call
	for call in "--json" "--list" "--only $file" "--list --json --only $file" "--dry-run --json --list" \
		"--json --only $BATS_TEST_TMPDIR/absent" "--json --only"; do
		# shellcheck disable=SC2086
		slim_json $call
		[ "$status" -eq 1 ] || { echo "call=$call status=$status"; return 1; }
		[ -z "$output" ] || { echo "call=$call output=$output"; return 1; }
		[[ "$stderr" == *"glimwell slim: "* ]] || { echo "call=$call stderr=$stderr"; return 1; }
	done
}

@test "slim --json --only refuses a selection that is not a list of app paths" {
	local file="$BATS_TEST_TMPDIR/selection" body
	for body in "" "path:/Applications/A.app" "app:Applications/A.app" "app:/Applications/A" \
		"app:/Applications/../A.app" "/Applications/A.app" $'app:/Applications/A\x01.app'; do
		printf '%s\n' "$body" > "$file"
		slim_json --json --only "$file"
		[ "$status" -eq 1 ] || { echo "body=$body status=$status"; return 1; }
		[ -z "$output" ] || { echo "body=$body output=$output"; return 1; }
		[[ "$stderr" == *"glimwell slim: --only: "* ]] || { echo "body=$body stderr=$stderr"; return 1; }
	done
	ln -s "$file" "$BATS_TEST_TMPDIR/link"
	slim_json --json --only "$BATS_TEST_TMPDIR/link"
	[ "$status" -eq 1 ]
	[[ "$stderr" == *"not a link"* ]] || return 1
}

@test "slim --list --json lists what can be slimmed and what is left out, and changes nothing" {
	need_fat_toolchain
	local app store
	app=$(make_fixture_app Alpha)
	store=$(make_fixture_app Store)
	mkdir -p "$store/Contents/_MASReceipt" "$APPS_ROOT/Plain.app/Contents"

	slim_json --list --json
	[ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == "start version=1 mode=\"list\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"progress index=1 total=3 name="* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"skipped app=\"$store\" name=\"Store\" reason=\"App Store app\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"skipped app=\"$APPS_ROOT/Plain.app\" name=\"Plain\" reason="* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"app app=\"$app\" name=\"Alpha\" bundle_id=\"com.example.molefixture.Alpha\" bytes="*" files=2 team=\"ABCDE12345\" running=false"* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"summary mode=\"list\" status=\"complete\" exit=0 apps=1 skipped=2 bytes="* ]] || { echo "$seen"; return 1; }
	[[ "$seen" != *" bytes=0"* ]] || { echo "$seen"; return 1; }

	[[ "$(archs "$app")" == *x86_64* ]] || return 1
	[ -z "$(ls -A "$TRASH_DIR")" ]
}

@test "slim --list --json with nothing to slim is a complete, empty list" {
	slim_json --list --json
	[ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"summary mode=\"list\" status=\"complete\" exit=0 apps=0 skipped=0 bytes=0"* ]] || { echo "$seen"; return 1; }
}

@test "slim --json --only slims the listed app and nothing else" {
	need_fat_toolchain
	local alpha beta
	alpha=$(make_fixture_app Alpha)
	beta=$(make_fixture_app Beta)

	slim_json --json --only "$(selection "$alpha")"
	[ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"app_start app=\"$alpha\" name=\"Alpha\""* ]] || { echo "$seen"; return 1; }
	local stage
	for stage in copy thin verify swap; do
		[[ "$seen" == *"stage app=\"$alpha\" stage=\"$stage\""* ]] || { echo "$seen"; return 1; }
	done
	[[ "$seen" == *"app_done app=\"$alpha\" status=\"slimmed\" bytes="*" reason=null"* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"summary mode=\"run\" status=\"complete\" exit=0 slimmed=1 kept=0 bytes="* ]] || { echo "$seen"; return 1; }
	[[ "$seen" != *"Beta"* ]] || { echo "$seen"; return 1; }

	[ "$(archs "$alpha")" = "arm64" ]
	codesign --verify --deep --strict "$alpha"
	[[ "$(archs "$beta")" == *x86_64* ]] || return 1
	# The untouched original is what went to the Trash.
	local trashed
	trashed=$(ls -A "$TRASH_DIR")
	[[ "$trashed" == Alpha.app.* ]] || { echo "trash=$trashed"; return 1; }
	[[ "$(lipo -archs "$TRASH_DIR/$trashed/Contents/MacOS/Alpha")" == *x86_64* ]] || return 1
}

@test "slim --json --only keeps an app the scan does not offer, with its reason" {
	need_fat_toolchain
	local store
	store=$(make_fixture_app Store)
	mkdir -p "$store/Contents/_MASReceipt" "$BATS_TEST_TMPDIR/elsewhere/Far.app/Contents"

	slim_json --json --only "$(selection "$store" "$BATS_TEST_TMPDIR/elsewhere/Far.app")"
	[ "$status" -eq 1 ] || { echo "$output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"app_done app=\"$store\" status=\"kept\" bytes=0 reason=\"App Store app\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"app_done app=\"$BATS_TEST_TMPDIR/elsewhere/Far.app\" status=\"kept\" bytes=0 reason=\"not an app in the Applications folders\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"summary mode=\"run\" status=\"complete\" exit=1 slimmed=0 kept=2 bytes=0"* ]] || { echo "$seen"; return 1; }
	[[ "$(archs "$store")" == *x86_64* ]] || return 1
	[ -z "$(ls -A "$TRASH_DIR")" ]
}

@test "slim --json --only keeps a running app and never quits it" {
	need_fat_toolchain
	local app
	app=$(make_fixture_app Alpha)
	EXTRA='slim_app_is_running() { return 0; }
		pkill() { echo PKILL >&2; }; killall() { echo KILLALL >&2; }; osascript() { echo OSASCRIPT >&2; }'

	slim_json --list --json
	[ "$status" -eq 0 ] || { echo "$output$stderr"; return 1; }
	[[ "$(events)" == *"app app=\"$app\""*"running=true"* ]] || { events; return 1; }

	slim_json --json --only "$(selection "$app")"
	[ "$status" -eq 1 ] || { echo "$output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"app_done app=\"$app\" status=\"kept\" bytes=0 reason=\"still running\""* ]] || { echo "$seen"; return 1; }
	[[ "$stderr" != *PKILL* && "$stderr" != *KILLALL* && "$stderr" != *OSASCRIPT* ]] || { echo "$stderr"; return 1; }
	[[ "$(archs "$app")" == *x86_64* ]] || return 1
	[ -z "$(ls -A "$TRASH_DIR")" ]
}

@test "slim --json --only keeps the original when the copy fails its checks" {
	need_fat_toolchain
	local app
	app=$(make_fixture_app Alpha)
	EXTRA='slim_verify_copy() { echo "Gatekeeper check failed"; return 1; }'

	slim_json --json --only "$(selection "$app")"
	[ "$status" -eq 1 ] || { echo "$output$stderr"; return 1; }
	[[ "$(events)" == *"app_done app=\"$app\" status=\"kept\" bytes=0 reason=\"Gatekeeper check failed\""* ]] || { events; return 1; }
	[[ "$(archs "$app")" == *x86_64* ]] || return 1
	[ -z "$(ls -A "$TRASH_DIR")" ]
}

@test "slim --json --only reports an app left in the Trash as missing" {
	need_fat_toolchain
	local app
	app=$(make_fixture_app Alpha)
	# The copy cannot be moved into place after the original left.
	EXTRA='mv() { if [[ "$1" == */app.*/Alpha.app ]]; then return 1; fi; command mv "$@"; }'

	slim_json --json --only "$(selection "$app")"
	[ "$status" -eq 1 ] || { echo "$output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"app_done app=\"$app\" status=\"missing\" bytes=0 reason=\"original is in the Trash, drag it back to $APPS_ROOT\""* ]] || { echo "$seen"; return 1; }
	[ ! -e "$app" ]
	[[ "$(ls -A "$TRASH_DIR")" == Alpha.app.* ]] || return 1
}

@test "slim --json --only finishes the app in hand when interrupted, then stops" {
	need_fat_toolchain
	local alpha beta
	alpha=$(make_fixture_app Alpha)
	beta=$(make_fixture_app Beta)
	EXTRA='ditto() { kill -INT $$; command ditto "$@"; }'

	slim_json --json --only "$(selection "$alpha" "$beta")"
	[ "$status" -eq 130 ] || { echo "status=$status $output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"app_done app=\"$alpha\" status=\"slimmed\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" != *"app_start app=\"$beta\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"summary mode=\"run\" status=\"cancelled\" exit=130 slimmed=1 kept=0"* ]] || { echo "$seen"; return 1; }
	[ "$(archs "$alpha")" = "arm64" ]
	[[ "$(archs "$beta")" == *x86_64* ]] || return 1
}

@test "slim --json --only stops after the app in hand when the cancel file appears" {
	need_fat_toolchain
	local alpha beta file
	alpha=$(make_fixture_app Alpha)
	beta=$(make_fixture_app Beta)
	file=$(selection "$alpha" "$beta")
	EXTRA="ditto() { : > '$file.cancel'; command ditto \"\$@\"; }"

	slim_json --json --only "$file"
	[ "$status" -eq 130 ] || { echo "status=$status $output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"app_done app=\"$alpha\" status=\"slimmed\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" != *"app_start app=\"$beta\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"summary mode=\"run\" status=\"cancelled\" exit=130 slimmed=1 kept=0"* ]] || { echo "$seen"; return 1; }
	[[ "$(archs "$beta")" == *x86_64* ]] || return 1
}

@test "slim --json --only ignores signals while it swaps the copy in" {
	need_fat_toolchain
	local alpha
	alpha=$(make_fixture_app Alpha)
	# A signal to the whole group arrives while the original is being moved.
	EXTRA='eval "$(declare -f mole_delete | sed "1s/mole_delete/_real_mole_delete/")"
		mole_delete() { echo "TRAP=$(trap -p INT)" >&2; _real_mole_delete "$@"; }'

	slim_json --json --only "$(selection "$alpha")"
	[ "$status" -eq 0 ] || { echo "status=$status $output$stderr"; return 1; }
	[[ "$stderr" == *"TRAP=trap -- '' SIGINT"* ]] || { echo "$stderr"; return 1; }
	[ "$(archs "$alpha")" = "arm64" ]
}

@test "slim --list --json stops at once when interrupted, with a summary" {
	need_fat_toolchain
	make_fixture_app Alpha > /dev/null
	EXTRA='slim_skip_reason() { kill -INT $$; }'

	slim_json --list --json
	[ "$status" -eq 130 ] || { echo "status=$status $output$stderr"; return 1; }
	[[ "$(events)" == *"summary mode=\"list\" status=\"cancelled\" exit=130"* ]] || { events; return 1; }
}

@test "slim --json reports an Intel Mac as unsupported" {
	HOST_ARM64=0 slim_json --list --json
	[ "$status" -eq 4 ] || { echo "status=$status $output$stderr"; return 1; }
	local seen
	seen=$(events)
	[[ "$seen" == *"error code=\"unsupported\""* ]] || { echo "$seen"; return 1; }
	[[ "$seen" == *"status=\"failed\" exit=4"* ]] || { echo "$seen"; return 1; }
}

@test "a slim --json run lets the deletion funnel move only the app in hand" {
	run env HOME="$HOME" PATH="$PATH" MO_NO_OPLOG=1 MOLE_TEST_MODE=1 GLIMWELL_SLIM_JSON=1 \
		_GLIMWELL_SJ_APP="$HOME/Applications/Evil.app" /bin/bash -c '
		source "$1"
		# Nothing inherited switches the mode on or names an app.
		[[ "$GLIMWELL_SLIM_JSON" == 0 && -z "$_GLIMWELL_SJ_APP" ]] || { echo INHERITED; exit 1; }
		mkdir -p "$HOME/Applications/A.app/Contents" "$HOME/Applications/B.app" "$HOME/Applications/A.appendix"
		GLIMWELL_SLIM_JSON=1
		# No app in hand: every path is refused.
		validate_path_for_deletion "$HOME/Applications/A.app" && { echo OPEN; exit 1; }
		_GLIMWELL_SJ_APP="$HOME/Applications/A.app"
		validate_path_for_deletion "$HOME/Applications/A.app" || { echo "app refused: $_MOLE_VALIDATION_REASON"; exit 1; }
		validate_path_for_deletion "$HOME/Applications/A.app/Contents" || { echo "inside refused"; exit 1; }
		for other in "$HOME/Applications/B.app" "$HOME/Applications/A.appendix" "$HOME/Applications"; do
			validate_path_for_deletion "$other" && { echo "let through: $other"; exit 1; }
			[[ "$_MOLE_VALIDATION_REASON" == "not selected" ]] || { echo "reason=$_MOLE_VALIDATION_REASON"; exit 1; }
		done
		echo FUNNEL_OK
	' bash "$PROJECT_ROOT/bin/slim.sh"
	[ "$status" -eq 0 ] || { echo "$output"; return 1; }
	[[ "$output" == *FUNNEL_OK* ]] || return 1
}
