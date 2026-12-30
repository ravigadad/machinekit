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
  mktest::assert_stub_called hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" "tok123" $'coding\nmusic'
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

@test "_register_mcp_servers adds a server for a missing tools bank" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_mcp_server_present "coding"
  mktest::stub_function claude
  hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" "tok" "coding"
  mktest::assert_stub_called claude "mcp" "add" "-s" "user" "-t" "http" "hindsight-coding" "http://memory-server:8888/mcp/coding/" "--header" "Authorization: Bearer tok"
}

@test "_register_mcp_servers skips a tools bank already registered" {
  mktest::stub_function hindsight_integration::claude_code::_mcp_server_present "coding"
  mktest::stub_function claude
  hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" "tok" "coding"
  mktest::assert_stub_not_called claude
}

@test "_register_mcp_servers does nothing when there are no tools banks" {
  mktest::stub_function claude
  hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" "tok" ""
  mktest::assert_stub_not_called claude
}

@test "_register_mcp_servers adds each missing bank in a multi-line list" {
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_mcp_server_present "coding"
  STUB_RETURN=1 mktest::stub_function hindsight_integration::claude_code::_mcp_server_present "personal"
  mktest::stub_function claude
  hindsight_integration::claude_code::_register_mcp_servers "http://memory-server:8888" "tok" $'coding\npersonal'
  mktest::assert_stub_called claude "mcp" "add" "-s" "user" "-t" "http" "hindsight-coding" "http://memory-server:8888/mcp/coding/" "--header" "Authorization: Bearer tok"
  mktest::assert_stub_called claude "mcp" "add" "-s" "user" "-t" "http" "hindsight-personal" "http://memory-server:8888/mcp/personal/" "--header" "Authorization: Bearer tok"
}

# --- _mcp_server_present ---

@test "_mcp_server_present is true when claude mcp list shows the server" {
  STUB_OUTPUT="hindsight-coding  http://memory-server:8888/mcp/coding/" mktest::stub_function claude "mcp" "list"
  hindsight_integration::claude_code::_mcp_server_present "coding"
}

@test "_mcp_server_present is false when the server is absent" {
  STUB_OUTPUT="some-other-server  http://example" mktest::stub_function claude "mcp" "list"
  run ! hindsight_integration::claude_code::_mcp_server_present "coding"
}

# --- _config_path ---

@test "_config_path points at the plugin config under HOME" {
  run hindsight_integration::claude_code::_config_path
  [ "$output" = "$HOME/.hindsight/claude-code.json" ]
}
