#!/usr/bin/env bats
# Tests for lib/modules/hindsight_integration/claude_code.sh

load "${BATS_TEST_DIRNAME}/../../../test_helper"

setup() {
  # shellcheck source=../../../../lib/modules/hindsight_integration/claude_code.sh
  source "$MACHINEKIT_DIR/lib/modules/hindsight_integration/claude_code.sh"

  # Allow-only logging collaborators — logging is mechanism, not contract.
  mktest::stub_function logging::dry_run
  mktest::stub_function logging::debug
}

# --- requires ---

@test "requires declares the claude_code dependency" {
  run hindsight_integration::claude_code::requires
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "claude_code" ]
}

# --- install ---

@test "install in dry-run reports and touches nothing" {
  mktest::stub_function input::is_dry_run
  mktest::stub_function hindsight_integration::claude_code::_ensure_marketplace
  mktest::stub_function hindsight_integration::claude_code::_ensure_plugin
  mktest::stub_function claude
  hindsight_integration::claude_code::install
  mktest::assert_stub_not_called hindsight_integration::claude_code::_ensure_marketplace
  mktest::assert_stub_not_called hindsight_integration::claude_code::_ensure_plugin
  mktest::assert_stub_not_called claude
  mktest::assert_stub_called logging::dry_run
}

@test "install settles the marketplace, then the plugin" {
  STUB_RETURN=1 mktest::stub_function input::is_dry_run
  mktest::stub_function hindsight_integration::claude_code::_ensure_marketplace
  mktest::stub_function hindsight_integration::claude_code::_ensure_plugin
  hindsight_integration::claude_code::install
  mktest::assert_stub_called_in_order hindsight_integration::claude_code::_ensure_marketplace
  mktest::assert_stub_called_in_order hindsight_integration::claude_code::_ensure_plugin
}

# --- _ensure_marketplace ---

stub_marketplace_changes() {
  mktest::stub_function hindsight_integration::claude_code::_remove_marketplace
  mktest::stub_function hindsight_integration::claude_code::_add_marketplace
}

@test "_ensure_marketplace adds the marketplace when none is registered" {
  STUB_OUTPUT="" mktest::stub_function hindsight_integration::claude_code::_registered_marketplace
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_is_pinned_marketplace ""
  stub_marketplace_changes
  hindsight_integration::claude_code::_ensure_marketplace
  mktest::assert_stub_not_called hindsight_integration::claude_code::_remove_marketplace
  mktest::assert_stub_called hindsight_integration::claude_code::_add_marketplace
}

@test "_ensure_marketplace replaces a marketplace registered from elsewhere" {
  STUB_OUTPUT="fake-marketplace" mktest::stub_function hindsight_integration::claude_code::_registered_marketplace
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_is_pinned_marketplace "fake-marketplace"
  stub_marketplace_changes
  hindsight_integration::claude_code::_ensure_marketplace
  mktest::assert_stub_called_in_order hindsight_integration::claude_code::_remove_marketplace
  mktest::assert_stub_called_in_order hindsight_integration::claude_code::_add_marketplace
}

@test "_ensure_marketplace leaves the pinned marketplace alone" {
  STUB_OUTPUT="fake-marketplace" mktest::stub_function hindsight_integration::claude_code::_registered_marketplace
  mktest::stub_function hindsight_integration::claude_code::_is_pinned_marketplace "fake-marketplace"
  stub_marketplace_changes
  hindsight_integration::claude_code::_ensure_marketplace
  mktest::assert_stub_not_called hindsight_integration::claude_code::_remove_marketplace
  mktest::assert_stub_not_called hindsight_integration::claude_code::_add_marketplace
}

@test "_ensure_marketplace stops when reading the registered marketplace fails" {
  STUB_EXIT=97 mktest::stub_function hindsight_integration::claude_code::_registered_marketplace
  mktest::stub_function hindsight_integration::claude_code::_is_pinned_marketplace
  stub_marketplace_changes
  run hindsight_integration::claude_code::_ensure_marketplace
  [ "$status" -eq 97 ]
  mktest::assert_stub_not_called hindsight_integration::claude_code::_add_marketplace
}

# --- _ensure_plugin ---

stub_plugin_changes() {
  mktest::stub_function hindsight_integration::claude_code::_install_plugin
  mktest::stub_function hindsight_integration::claude_code::_update_plugin
}

@test "_ensure_plugin installs the plugin when absent" {
  STUB_OUTPUT="false" mktest::stub_function hindsight_integration::claude_code::_plugin_installed
  stub_plugin_changes
  hindsight_integration::claude_code::_ensure_plugin
  mktest::assert_stub_called hindsight_integration::claude_code::_install_plugin
  mktest::assert_stub_not_called hindsight_integration::claude_code::_update_plugin
}

@test "_ensure_plugin updates the plugin when present" {
  STUB_OUTPUT="true" mktest::stub_function hindsight_integration::claude_code::_plugin_installed
  stub_plugin_changes
  hindsight_integration::claude_code::_ensure_plugin
  mktest::assert_stub_called hindsight_integration::claude_code::_update_plugin
  mktest::assert_stub_not_called hindsight_integration::claude_code::_install_plugin
}

@test "_ensure_plugin stops when reading the installed plugins fails" {
  STUB_EXIT=97 mktest::stub_function hindsight_integration::claude_code::_plugin_installed
  stub_plugin_changes
  run hindsight_integration::claude_code::_ensure_plugin
  [ "$status" -eq 97 ]
  mktest::assert_stub_not_called hindsight_integration::claude_code::_install_plugin
  mktest::assert_stub_not_called hindsight_integration::claude_code::_update_plugin
}

# --- _registered_marketplace ---

@test "_registered_marketplace returns the hindsight entry" {
  STUB_OUTPUT='[{"name":"other","source":"github"},{"name":"hindsight","source":"fake-source"}]' \
    mktest::stub_function hindsight_integration::claude_code::_claude_plugin marketplace list --json
  run hindsight_integration::claude_code::_registered_marketplace
  [ "$status" -eq 0 ]
  [ "$output" = '{"name":"hindsight","source":"fake-source"}' ]
}

@test "_registered_marketplace returns nothing when hindsight isn't registered" {
  STUB_OUTPUT='[{"name":"other","source":"github"}]' \
    mktest::stub_function hindsight_integration::claude_code::_claude_plugin marketplace list --json
  run hindsight_integration::claude_code::_registered_marketplace
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "_registered_marketplace fails when the marketplaces can't be listed" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_claude_plugin marketplace list --json
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_registered_marketplace
  MATCH="marketplaces" mktest::assert_stub_called lifecycle::fail
}

@test "_registered_marketplace fails when the listing isn't JSON" {
  STUB_OUTPUT="not json" mktest::stub_function hindsight_integration::claude_code::_claude_plugin marketplace list --json
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_registered_marketplace
  MATCH="marketplaces" mktest::assert_stub_called lifecycle::fail
}

# --- _is_pinned_marketplace ---

marketplace_json() {
  jq -nc --arg source "$1" --arg url "$2" --arg ref "$3" \
    '{name: "hindsight", source: $source, url: $url, ref: $ref}'
}

@test "_is_pinned_marketplace accepts the pinned repository and tag" {
  hindsight_integration::claude_code::_is_pinned_marketplace \
    "$(marketplace_json git "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL" "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG")"
}

@test "_is_pinned_marketplace rejects another tag" {
  run ! hindsight_integration::claude_code::_is_pinned_marketplace \
    "$(marketplace_json git "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL" "fake-tag")"
}

@test "_is_pinned_marketplace rejects another repository" {
  run ! hindsight_integration::claude_code::_is_pinned_marketplace \
    "$(marketplace_json git "https://example.com/fake.git" "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG")"
}

@test "_is_pinned_marketplace rejects a github shorthand source" {
  run ! hindsight_integration::claude_code::_is_pinned_marketplace \
    '{"name":"hindsight","source":"github","repo":"fake-owner/fake-repo"}'
}

@test "_is_pinned_marketplace rejects an absent marketplace" {
  run ! hindsight_integration::claude_code::_is_pinned_marketplace ""
}

# --- _remove_marketplace ---

@test "_remove_marketplace removes the hindsight marketplace" {
  mktest::stub_function hindsight_integration::claude_code::_claude_plugin
  hindsight_integration::claude_code::_remove_marketplace
  mktest::assert_stub_called hindsight_integration::claude_code::_claude_plugin marketplace remove hindsight
}

@test "_remove_marketplace fails when the removal fails" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_claude_plugin marketplace remove hindsight
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_remove_marketplace
  MATCH="remove" mktest::assert_stub_called lifecycle::fail
}

# --- _add_marketplace ---

@test "_add_marketplace adds the pinned tag, checking out only the plugin" {
  mktest::stub_function hindsight_integration::claude_code::_claude_plugin
  hindsight_integration::claude_code::_add_marketplace
  mktest::assert_stub_called hindsight_integration::claude_code::_claude_plugin marketplace add \
    "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL#$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG" \
    --sparse .claude-plugin hindsight-integrations/claude-code
}

@test "_add_marketplace fails when the add fails" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_claude_plugin
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_add_marketplace
  MATCH="add" mktest::assert_stub_called lifecycle::fail
}

# --- _plugin_installed ---

@test "_plugin_installed is true when the plugin is installed for the user" {
  STUB_OUTPUT='[{"id":"other@fake","scope":"user"},{"id":"hindsight-memory@hindsight","scope":"user"}]' \
    mktest::stub_function hindsight_integration::claude_code::_claude_plugin list --json
  run hindsight_integration::claude_code::_plugin_installed
  [ "$status" -eq 0 ]
  [ "$output" = "true" ]
}

@test "_plugin_installed is false when only a project has the plugin" {
  STUB_OUTPUT='[{"id":"hindsight-memory@hindsight","scope":"project"}]' \
    mktest::stub_function hindsight_integration::claude_code::_claude_plugin list --json
  run hindsight_integration::claude_code::_plugin_installed
  [ "$status" -eq 0 ]
  [ "$output" = "false" ]
}

@test "_plugin_installed fails when the plugins can't be listed" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_claude_plugin list --json
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_plugin_installed
  MATCH="plugins" mktest::assert_stub_called lifecycle::fail
}

# --- _install_plugin ---

@test "_install_plugin installs the plugin from the hindsight marketplace" {
  mktest::stub_function hindsight_integration::claude_code::_claude_plugin
  hindsight_integration::claude_code::_install_plugin
  mktest::assert_stub_called hindsight_integration::claude_code::_claude_plugin install hindsight-memory@hindsight
}

@test "_install_plugin fails when the install fails" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_claude_plugin install hindsight-memory@hindsight
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_install_plugin
  MATCH="install" mktest::assert_stub_called lifecycle::fail
}

# --- _update_plugin ---

@test "_update_plugin updates the user's install" {
  mktest::stub_function hindsight_integration::claude_code::_claude_plugin
  hindsight_integration::claude_code::_update_plugin
  mktest::assert_stub_called hindsight_integration::claude_code::_claude_plugin update hindsight-memory@hindsight --scope user
}

@test "_update_plugin fails when the update fails" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_claude_plugin update hindsight-memory@hindsight --scope user
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_update_plugin
  MATCH="update" mktest::assert_stub_called lifecycle::fail
}

# --- _claude_plugin ---

@test "_claude_plugin runs claude plugin from the root directory" {
  claude() { printf '%s|' "$PWD" "$@"; }
  run hindsight_integration::claude_code::_claude_plugin fake-command --fake-flag
  [ "$status" -eq 0 ]
  [ "$output" = "/|plugin|fake-command|--fake-flag|" ]
}

@test "_claude_plugin reports claude's failure" {
  STUB_RETURN=3 mktest::stub_function claude plugin fake-command
  run hindsight_integration::claude_code::_claude_plugin fake-command
  [ "$status" -eq 3 ]
}

# --- config_present ---

@test "config_present is true when the config file exists" {
  local cfg; cfg=$(mktemp)
  STUB_OUTPUT="$cfg" mktest::stub_function hindsight_integration::claude_code::_config_path
  hindsight_integration::claude_code::config_present
}

@test "config_present is false when the config file is absent" {
  STUB_OUTPUT="/nonexistent/claude-code.json" mktest::stub_function hindsight_integration::claude_code::_config_path
  run ! hindsight_integration::claude_code::config_present
}

# --- write_config ---

@test "write_config writes a 600 json with the connection and bank settings" {
  local dest; dest="$(mktemp -d)/sub/claude-code.json"
  STUB_OUTPUT="$dest" mktest::stub_function hindsight_integration::claude_code::_config_path
  mktest::stub_function hindsight_integration::claude_code::_require_supported_version
  mktest::stub_function hindsight_integration::claude_code::_register_mcp_servers
  STUB_OUTPUT='{}' mktest::stub_function hindsight_integration::claude_code::_retain_config_json '{}'
  hindsight_integration::claude_code::write_config "http://memory-server:8888" "tok123" "work" $'coding\npersonal' $'coding\nmusic' '{}'
  [ "$(mktest::file_mode "$dest")" = "600" ]
  [ "$(jq -r '.hindsightApiUrl' "$dest")" = "http://memory-server:8888" ]
  [ "$(jq -r '.hindsightApiToken' "$dest")" = "tok123" ]
  [ "$(jq -r '.bankIdPrefix' "$dest")" = "work" ]
  [ "$(jq -r '.dynamicBankId' "$dest")" = "true" ]
  [ "$(jq -c '.dynamicBankGranularity' "$dest")" = '["project"]' ]
  [ "$(jq -c '.recallAdditionalBanks' "$dest")" = '["coding","personal"]' ]
  mktest::assert_stub_called hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" $'coding\nmusic'
}

@test "write_config emits an empty recallAdditionalBanks when none are configured" {
  local dest; dest="$(mktemp -d)/sub/claude-code.json"
  STUB_OUTPUT="$dest" mktest::stub_function hindsight_integration::claude_code::_config_path
  mktest::stub_function hindsight_integration::claude_code::_register_mcp_servers
  STUB_OUTPUT='{}' mktest::stub_function hindsight_integration::claude_code::_retain_config_json '{}'
  hindsight_integration::claude_code::write_config "http://memory-server:8888" "tok123" "coding" "" "" '{}'
  [ "$(jq -c '.recallAdditionalBanks' "$dest")" = '[]' ]
}

@test "write_config folds the translated retain tuning into the written config" {
  local dest; dest="$(mktemp -d)/sub/claude-code.json"
  STUB_OUTPUT="$dest" mktest::stub_function hindsight_integration::claude_code::_config_path
  mktest::stub_function hindsight_integration::claude_code::_register_mcp_servers
  STUB_OUTPUT='{"fakeRetainKey":"fake-value"}' mktest::stub_function \
    hindsight_integration::claude_code::_retain_config_json '{"retain_mode":"chunked"}'
  hindsight_integration::claude_code::write_config "http://memory-server:8888" "tok123" "coding" "" "" '{"retain_mode":"chunked"}'
  [ "$(jq -r '.fakeRetainKey' "$dest")" = "fake-value" ]
  # The connection settings survive the merge.
  [ "$(jq -r '.hindsightApiUrl' "$dest")" = "http://memory-server:8888" ]
}

@test "write_config keeps the token out of jq's arguments" {
  local dest; dest="$(mktemp -d)/sub/claude-code.json"
  STUB_OUTPUT="$dest" mktest::stub_function hindsight_integration::claude_code::_config_path
  STUB_OUTPUT='{}' mktest::stub_function hindsight_integration::claude_code::_retain_config_json '{}'
  mktest::stub_function hindsight_integration::claude_code::_register_mcp_servers
  jq() { printf '%s\n' "$@" >> "$BATS_TEST_TMPDIR/jq.arguments"; command jq "$@"; }
  hindsight_integration::claude_code::write_config "http://memory-server:8888" "tok123" "coding" "" "" '{}'
  run cat "$BATS_TEST_TMPDIR/jq.arguments"
  [[ "$output" == *"hindsightApiToken"* ]]
  [[ "$output" != *"tok123"* ]]
}

@test "write_config changes nothing when tools banks need a newer Claude Code" {
  local dest="$BATS_TEST_TMPDIR/sub/claude-code.json"
  STUB_OUTPUT="$dest" mktest::stub_function hindsight_integration::claude_code::_config_path
  STUB_OUTPUT='{}' mktest::stub_function hindsight_integration::claude_code::_retain_config_json '{}'
  STUB_EXIT=97 mktest::stub_function hindsight_integration::claude_code::_require_supported_version
  mktest::stub_function hindsight_integration::claude_code::_register_mcp_servers
  run hindsight_integration::claude_code::write_config "http://memory-server:8888" "tok123" "coding" "" "fake-bank" '{}'
  [ "$status" -eq 97 ]
  [ ! -e "$(dirname "$dest")" ]
  mktest::assert_stub_not_called hindsight_integration::claude_code::_register_mcp_servers
}

@test "write_config accepts any Claude Code version when there are no tools banks" {
  local dest="$BATS_TEST_TMPDIR/sub/claude-code.json"
  STUB_OUTPUT="$dest" mktest::stub_function hindsight_integration::claude_code::_config_path
  STUB_OUTPUT='{}' mktest::stub_function hindsight_integration::claude_code::_retain_config_json '{}'
  STUB_EXIT=97 mktest::stub_function hindsight_integration::claude_code::_require_supported_version
  mktest::stub_function hindsight_integration::claude_code::_register_mcp_servers
  run hindsight_integration::claude_code::write_config "http://memory-server:8888" "tok123" "coding" "fake-bank" "" '{}'
  [ "$status" -eq 0 ]
  [ -f "$dest" ]
}

# --- _require_supported_version ---

@test "_require_supported_version accepts a version that meets the minimum" {
  STUB_OUTPUT="fake-version" mktest::stub_function hindsight_integration::claude_code::_claude_version
  mktest::stub_function hindsight_integration::claude_code::_version_at_least \
    "fake-version" "$_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION"
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run hindsight_integration::claude_code::_require_supported_version
  [ "$status" -eq 0 ]
}

@test "_require_supported_version fails, naming both versions, below the minimum" {
  STUB_OUTPUT="fake-version" mktest::stub_function hindsight_integration::claude_code::_claude_version
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_version_at_least \
    "fake-version" "$_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION"
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_require_supported_version
  MATCH="$_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION.*fake-version" mktest::assert_stub_called lifecycle::fail
}

@test "_require_supported_version stops when reading the version fails" {
  STUB_EXIT=97 mktest::stub_function hindsight_integration::claude_code::_claude_version
  mktest::stub_function hindsight_integration::claude_code::_version_at_least
  run hindsight_integration::claude_code::_require_supported_version
  [ "$status" -eq 97 ]
}

# --- _claude_version ---

@test "_claude_version returns the number from claude --version" {
  STUB_OUTPUT="12.34.567 (Claude Code)" mktest::stub_function claude --version
  run hindsight_integration::claude_code::_claude_version
  [ "$status" -eq 0 ]
  [ "$output" = "12.34.567" ]
}

@test "_claude_version fails when claude --version fails" {
  STUB_OUTPUT="12.34.567 (Claude Code)" STUB_RETURN=1 mktest::stub_function claude --version
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_claude_version
  MATCH="could not read" mktest::assert_stub_called lifecycle::fail
}

@test "_claude_version fails when claude --version's output doesn't start with a version" {
  STUB_OUTPUT="1234-56-78 12.34.567" mktest::stub_function claude --version
  STUB_EXIT=1 mktest::stub_function lifecycle::fail
  run ! hindsight_integration::claude_code::_claude_version
  MATCH="could not read" mktest::assert_stub_called lifecycle::fail
}

# --- _version_at_least ---

@test "_version_at_least accepts the minimum and anything newer" {
  hindsight_integration::claude_code::_version_at_least "2.1.85" "2.1.85"
  hindsight_integration::claude_code::_version_at_least "2.1.100" "2.1.85"
  hindsight_integration::claude_code::_version_at_least "2.2.0" "2.1.85"
  hindsight_integration::claude_code::_version_at_least "10.0.0" "2.1.85"
}

@test "_version_at_least rejects anything older" {
  run ! hindsight_integration::claude_code::_version_at_least "2.1.84" "2.1.85"
  run ! hindsight_integration::claude_code::_version_at_least "2.1.9" "2.1.85"
  run ! hindsight_integration::claude_code::_version_at_least "2.0.100" "2.1.85"
  run ! hindsight_integration::claude_code::_version_at_least "1.9.100" "2.1.85"
}

# --- _retain_config_json ---

@test "_retain_config_json translates machinekit's keys to the plugin's schema" {
  run hindsight_integration::claude_code::_retain_config_json \
    '{"retain_mode":"chunked","retain_every_n_turns":10,"retain_overlap_turns":2}'
  [ "$(jq -r '.retainMode' <<< "$output")" = "chunked" ]
  [ "$(jq -r '.retainEveryNTurns' <<< "$output")" = "10" ]
  [ "$(jq -r '.retainOverlapTurns' <<< "$output")" = "2" ]
  # Translation must not stringify the counts the plugin does arithmetic on.
  [ "$(jq -r '.retainEveryNTurns | type' <<< "$output")" = "number" ]
}

@test "_retain_config_json omits the keys absent from the retain settings" {
  run hindsight_integration::claude_code::_retain_config_json '{"retain_mode":"chunked"}'
  [ "$(jq -c 'keys' <<< "$output")" = '["retainMode"]' ]
}

@test "_retain_config_json is an empty object when no retain tuning is set" {
  run hindsight_integration::claude_code::_retain_config_json '{}'
  [ "$(jq -c '.' <<< "$output")" = '{}' ]
}

# --- _register_mcp_servers ---

@test "_register_mcp_servers ensures a server at each bank's URL" {
  mktest::stub_function hindsight_integration::claude_code::_ensure_mcp_server
  run hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" $'coding\nmusic'
  [ "$status" -eq 0 ]
  TIMES=2 mktest::assert_stub_called hindsight_integration::claude_code::_ensure_mcp_server
  mktest::assert_stub_called hindsight_integration::claude_code::_ensure_mcp_server \
    "coding" "http://memory-server:8888/mcp/coding/"
  mktest::assert_stub_called hindsight_integration::claude_code::_ensure_mcp_server \
    "music" "http://memory-server:8888/mcp/music/"
}

@test "_register_mcp_servers drops a trailing slash from the server URL" {
  mktest::stub_function hindsight_integration::claude_code::_ensure_mcp_server
  run hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888/" "coding"
  [ "$status" -eq 0 ]
  mktest::assert_stub_called hindsight_integration::claude_code::_ensure_mcp_server \
    "coding" "http://memory-server:8888/mcp/coding/"
}

@test "_register_mcp_servers does nothing when there are no tools banks" {
  mktest::stub_function hindsight_integration::claude_code::_ensure_mcp_server
  run hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" ""
  [ "$status" -eq 0 ]
  mktest::assert_stub_not_called hindsight_integration::claude_code::_ensure_mcp_server
}

# --- _ensure_mcp_server ---

@test "_ensure_mcp_server registers a user-scope server for a bank without one" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_mcp_server_present "fake-bank"
  STUB_OUTPUT="fake-json" mktest::stub_function \
    hindsight_integration::claude_code::_mcp_server_json "http://fake-server/fake-path/"
  mktest::stub_function claude
  hindsight_integration::claude_code::_ensure_mcp_server "fake-bank" "http://fake-server/fake-path/"
  mktest::assert_stub_called claude mcp add-json -s user hindsight-fake-bank fake-json
}

@test "_ensure_mcp_server leaves a bank's existing server alone" {
  mktest::stub_function hindsight_integration::claude_code::_mcp_server_present "fake-bank"
  mktest::stub_function hindsight_integration::claude_code::_mcp_server_json
  mktest::stub_function claude
  hindsight_integration::claude_code::_ensure_mcp_server "fake-bank" "http://fake-server/fake-path/"
  mktest::assert_stub_not_called claude
}

# --- _mcp_server_json ---

@test "_mcp_server_json describes an HTTP server that gets its headers from a command" {
  STUB_OUTPUT='fake "quoted" command' mktest::stub_function hindsight_integration::claude_code::_headers_helper
  run hindsight_integration::claude_code::_mcp_server_json "http://fake-server/mcp/fake-bank/"
  [ "$status" -eq 0 ]
  [ "$(jq -cS . <<< "$output")" = \
    '{"headersHelper":"fake \"quoted\" command","type":"http","url":"http://fake-server/mcp/fake-bank/"}' ]
}

# --- _headers_helper ---

@test "_headers_helper is a command that prints the config file's current token as a header" {
  local config_path="$BATS_TEST_TMPDIR/it's a \$HOME dir/config.json" headers_helper
  mkdir -p "$(dirname "$config_path")"
  STUB_OUTPUT="$config_path" mktest::stub_function hindsight_integration::claude_code::_config_path
  headers_helper="$(hindsight_integration::claude_code::_headers_helper)"
  printf '{"hindsightApiUrl":"http://fake-server","hindsightApiToken":"fake-token"}' > "$config_path"
  run env PATH= CLAUDE_CODE_MCP_SERVER_URL="http://fake-server/mcp/fake-bank/" /bin/sh -c "$headers_helper"
  [ "$status" -eq 0 ]
  [ "$output" = '{"Authorization":"Bearer fake-token"}' ]
}

@test "_headers_helper's command ignores a trailing slash on the config file's server URL" {
  local config_path="$BATS_TEST_TMPDIR/config.json" headers_helper
  STUB_OUTPUT="$config_path" mktest::stub_function hindsight_integration::claude_code::_config_path
  printf '{"hindsightApiUrl":"http://fake-server/","hindsightApiToken":"fake-token"}' > "$config_path"
  headers_helper="$(hindsight_integration::claude_code::_headers_helper)"
  run env CLAUDE_CODE_MCP_SERVER_URL="http://fake-server/mcp/fake-bank/" /bin/sh -c "$headers_helper"
  [ "$status" -eq 0 ]
  [ "$output" = '{"Authorization":"Bearer fake-token"}' ]
}

@test "_headers_helper's command prints no token for another server" {
  local config_path="$BATS_TEST_TMPDIR/config.json" headers_helper
  STUB_OUTPUT="$config_path" mktest::stub_function hindsight_integration::claude_code::_config_path
  printf '{"hindsightApiUrl":"http://fake-server","hindsightApiToken":"fake-token"}' > "$config_path"
  headers_helper="$(hindsight_integration::claude_code::_headers_helper)"
  run env CLAUDE_CODE_MCP_SERVER_URL="http://fake-server.other/http://fake-server/mcp/fake-bank/" /bin/sh -c "$headers_helper"
  [ "$status" -eq 0 ]
  [ "$output" = '{}' ]
}

@test "_headers_helper's command fails without printing the token when Claude Code doesn't give the server's URL" {
  local config_path="$BATS_TEST_TMPDIR/config.json" headers_helper
  STUB_OUTPUT="$config_path" mktest::stub_function hindsight_integration::claude_code::_config_path
  printf '{"hindsightApiUrl":"http://fake-server","hindsightApiToken":"fake-token"}' > "$config_path"
  headers_helper="$(hindsight_integration::claude_code::_headers_helper)"
  run env -u CLAUDE_CODE_MCP_SERVER_URL /bin/sh -c "$headers_helper"
  [ "$status" -ne 0 ]
  [[ "$output" != *"fake-token"* ]]
}

# --- _mcp_server_present ---

@test "_mcp_server_present is true, and prints nothing, when claude has the bank's server" {
  STUB_OUTPUT="fake-server-details" STUB_ERROR="fake-warning" \
    mktest::stub_function claude mcp get hindsight-coding
  run hindsight_integration::claude_code::_mcp_server_present "coding"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "_mcp_server_present is false when claude doesn't have the bank's server" {
  STUB_RETURN=1 mktest::stub_function claude mcp get hindsight-coding
  run ! hindsight_integration::claude_code::_mcp_server_present "coding"
  mktest::assert_stub_called claude mcp get hindsight-coding
}

@test "_mcp_server_present looks from the root directory" {
  claude() { printf '%s' "$PWD" > "$BATS_TEST_TMPDIR/claude.directory"; }
  hindsight_integration::claude_code::_mcp_server_present "coding"
  [ "$(cat "$BATS_TEST_TMPDIR/claude.directory")" = "/" ]
}

# --- _config_path ---

@test "_config_path points at the plugin config under HOME" {
  run hindsight_integration::claude_code::_config_path
  [ "$output" = "$HOME/.hindsight/claude-code.json" ]
}
