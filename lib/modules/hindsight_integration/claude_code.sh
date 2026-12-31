#!/usr/bin/env bash
# hindsight_integration::claude_code — the Claude Code agent integration. Sourced
# by hindsight_integration.sh, which owns the shared config (server location,
# tenant key, bank prefix) and calls into the contract every integration submodule
# provides:
#   requires        — agent tool module this integration needs installed
#   install         — set up the agent's plugin/integration (idempotent)
#   write_config    — point the agent at the server: write its config file and
#                     register tools-bank MCP servers
#                     (URL, TOKEN, BANK_ID_PREFIX, RECALL_BANKS, TOOLS_BANKS,
#                     RETAIN_SETTINGS)
#   config_present  — whether that config already exists (for create-once)

# A fork, because the upstream marketplace no longer carries the plugin, and
# upstream's last release allows mcp 2.x, which the plugin's MCP server can't start
# with.
_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL="https://github.com/ravigadad/hindsight.git"
# Each new fork tag must set the version in the plugin's plugin.json to one that no
# upstream release or earlier fork tag has used. Claude Code identifies a plugin's
# files by version alone, so if a version is reused, a profile may keep its old files.
_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG="claude-code-v0.7.6-fork.1"
_HINDSIGHT_CLAUDE_CODE_MCP_PATH="/mcp/"
# The first version that sets CLAUDE_CODE_MCP_SERVER_URL for a headersHelper command.
_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION="2.1.85"

# This integration needs the Claude Code CLI; the resolver installs claude_code
# before the integration's own install runs (so no preflight CLI check — that
# would fail on a fresh machine, where all preflights run before any install).
hindsight_integration::claude_code::requires() {
  printf 'claude_code\n'
}

hindsight_integration::claude_code::install() {
  if input::is_dry_run; then
    logging::dry_run "would ensure the hindsight-memory plugin is installed from $_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL at $_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG, replacing any other hindsight marketplace"
    return 0
  fi
  hindsight_integration::claude_code::_ensure_marketplace
  hindsight_integration::claude_code::_ensure_plugin
}

# `claude plugin marketplace add` fails while settings.json lists a marketplace named
# "hindsight" with another source.
hindsight_integration::claude_code::_ensure_marketplace() {
  local marketplace
  marketplace=${ hindsight_integration::claude_code::_registered_marketplace; }
  if hindsight_integration::claude_code::_is_pinned_marketplace "$marketplace"; then
    logging::debug "hindsight_integration::claude_code: hindsight marketplace already at $_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG"
    return 0
  fi
  if [ -n "$marketplace" ]; then
    hindsight_integration::claude_code::_remove_marketplace
  fi
  hindsight_integration::claude_code::_add_marketplace
}

# Removing an old marketplace also uninstalls its plugins, but `claude plugin
# marketplace list` can leave the old one out when another profile that shares this
# one's settings.json has already switched to the pinned marketplace. The old one is
# then never removed, and its plugin is still installed when this function runs.
hindsight_integration::claude_code::_ensure_plugin() {
  local plugin_installed
  plugin_installed=${ hindsight_integration::claude_code::_plugin_installed; }
  if [ "$plugin_installed" = true ]; then
    hindsight_integration::claude_code::_update_plugin
  else
    hindsight_integration::claude_code::_install_plugin
  fi
}

hindsight_integration::claude_code::_registered_marketplace() {
  local marketplaces
  { marketplaces=$(hindsight_integration::claude_code::_claude_plugin marketplace list --json) \
      && jq -c '.[] | select(.name == "hindsight")' <<< "$marketplaces"; } \
    || lifecycle::fail "hindsight_integration: could not read Claude Code's plugin marketplaces (claude plugin marketplace list --json)."
}

hindsight_integration::claude_code::_is_pinned_marketplace() {
  jq -e --arg url "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL" --arg tag "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG" \
    '.source == "git" and .url == $url and .ref == $tag' <<< "$1" >/dev/null
}

hindsight_integration::claude_code::_remove_marketplace() {
  hindsight_integration::claude_code::_claude_plugin marketplace remove hindsight \
    || lifecycle::fail "hindsight_integration: could not remove the existing hindsight marketplace from Claude Code. Fix the error above and re-apply."
}

hindsight_integration::claude_code::_add_marketplace() {
  hindsight_integration::claude_code::_claude_plugin marketplace add \
    "$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_URL#$_HINDSIGHT_CLAUDE_CODE_MARKETPLACE_TAG" \
    --sparse .claude-plugin hindsight-integrations/claude-code \
    || lifecycle::fail "hindsight_integration: could not add the hindsight marketplace to Claude Code. Fix the error above and re-apply."
}

# Prints true or false rather than returning it, so a failed read stops the run
# instead of passing for "not installed". A project's own install doesn't count:
# it covers only that project.
hindsight_integration::claude_code::_plugin_installed() {
  local plugins
  { plugins=$(hindsight_integration::claude_code::_claude_plugin list --json) \
      && jq 'any(.[]; .id == "hindsight-memory@hindsight" and .scope == "user")' <<< "$plugins"; } \
    || lifecycle::fail "hindsight_integration: could not read Claude Code's installed plugins (claude plugin list --json)."
}

hindsight_integration::claude_code::_install_plugin() {
  hindsight_integration::claude_code::_claude_plugin install hindsight-memory@hindsight \
    || lifecycle::fail "hindsight_integration: could not install the hindsight-memory plugin in Claude Code. Fix the error above and re-apply."
}

hindsight_integration::claude_code::_update_plugin() {
  hindsight_integration::claude_code::_claude_plugin update hindsight-memory@hindsight --scope user \
    || lifecycle::fail "hindsight_integration: could not update the hindsight-memory plugin in Claude Code. Fix the error above and re-apply."
}

# `claude plugin` also edits the .claude/settings.json of the directory it runs in.
# From $HOME that file is the default profile's, even when CLAUDE_CONFIG_DIR selects
# another, so run it from a directory that has no project settings.
hindsight_integration::claude_code::_claude_plugin() {
  ( cd / && claude plugin "$@" )
}

hindsight_integration::claude_code::config_present() {
  [ -f "$(hindsight_integration::claude_code::_config_path)" ]
}

# recall_banks and tools_banks are newline-delimited. The plugin gives each project
# its own bank, named `<prefix>-<repo>`, and only reads from the recall banks. jq
# reads the token on stdin because other local users can see a process's arguments.
hindsight_integration::claude_code::write_config() {
  local url="$1" token="$2" prefix="$3" recall_banks="$4" tools_banks="$5" retain_settings="$6"
  local config_path dir recall_json retain_json
  # Check before writing the config file, because later applies skip registration
  # once that file exists.
  if [ -n "$tools_banks" ]; then
    hindsight_integration::claude_code::_require_supported_version
  fi
  config_path="$(hindsight_integration::claude_code::_config_path)"
  dir="$(dirname "$config_path")"
  mkdir -p "$dir"
  chmod 700 "$dir"
  recall_json="$(printf '%s' "$recall_banks" | jq -Rsc 'split("\n") | map(select(length > 0))')"
  retain_json="$(hindsight_integration::claude_code::_retain_config_json "$retain_settings")"
  printf '%s' "$token" | jq -Rs --arg url "$url" --arg prefix "$prefix" \
    --argjson recall "$recall_json" --argjson retain "$retain_json" '{
    hindsightApiUrl: $url,
    hindsightApiToken: .,
    dynamicBankId: true,
    dynamicBankGranularity: ["project"],
    bankIdPrefix: $prefix,
    recallAdditionalBanks: $recall
  } + $retain' > "$config_path"
  chmod 600 "$config_path"
  hindsight_integration::claude_code::_register_mcp_servers "$url" "$tools_banks"
}

hindsight_integration::claude_code::_require_supported_version() {
  local version
  version=${ hindsight_integration::claude_code::_claude_version; }
  hindsight_integration::claude_code::_version_at_least "$version" "$_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION" \
    || lifecycle::fail "hindsight_integration: the MCP servers for tool_use_banks need Claude Code $_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION or newer, but this machine has $version. Run 'claude update' and re-apply."
}

hindsight_integration::claude_code::_claude_version() {
  local version_output
  { version_output=$(claude --version) \
      && [[ "$version_output" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]; } \
    || lifecycle::fail "hindsight_integration: could not read Claude Code's version. The MCP servers for tool_use_banks need $_HINDSIGHT_CLAUDE_CODE_MINIMUM_VERSION or newer. Re-apply once 'claude --version' runs without an error and its output starts with the version number."
  printf '%s\n' "${BASH_REMATCH[0]}"
}

hindsight_integration::claude_code::_version_at_least() {
  local version="$1" minimum="$2"
  printf '%s\n' "$minimum" "$version" | sort -VC
}

# The plugin's config schema is camelCase, machinekit's blueprint keys are
# snake_case. Translating here rather than in the shared layer keeps knowledge of
# the foreign schema inside the submodule that owns the file it lands in. A key
# the operator never set arrives absent and stays absent, so the plugin applies
# its own default rather than one machinekit invented.
hindsight_integration::claude_code::_retain_config_json() {
  local retain_settings="$1"
  jq -c '{
    retainMode: .retain_mode,
    retainEveryNTurns: .retain_every_n_turns,
    retainOverlapTurns: .retain_overlap_turns
  } | with_entries(select(.value != null))' <<< "$retain_settings"
}

# At a URL that ends in a bank's ID, Hindsight offers tools for that bank only.
hindsight_integration::claude_code::_register_mcp_servers() {
  local url="$1" tools_banks="$2" bank mcp_base_url
  mcp_base_url="${url%/}$_HINDSIGHT_CLAUDE_CODE_MCP_PATH"
  while IFS= read -u 3 -r bank; do
    [ -n "$bank" ] || continue
    hindsight_integration::claude_code::_ensure_mcp_server "$bank" "$mcp_base_url$bank/"
  done 3<<< "$tools_banks"
}

hindsight_integration::claude_code::_ensure_mcp_server() {
  local bank="$1" url="$2" server_json
  if hindsight_integration::claude_code::_mcp_server_present "$bank"; then
    return 0
  fi
  server_json="$(hindsight_integration::claude_code::_mcp_server_json "$url")"
  claude mcp add-json -s user "hindsight-$bank" "$server_json"
}

hindsight_integration::claude_code::_mcp_server_json() {
  local url="$1" headers_helper
  headers_helper="$(hindsight_integration::claude_code::_headers_helper)"
  jq -nc --arg url "$url" --arg headers_helper "$headers_helper" \
    '{type: "http", url: $url, headersHelper: $headers_helper}'
}

# Claude Code runs the printed command each time it connects to a server, and sends
# the JSON object that the command outputs as headers. A fixed header would put the
# token in the arguments of `claude mcp add-json`. The command checks the server's URL
# because an old server can stay registered after the config file has a new server's
# token.
hindsight_integration::claude_code::_headers_helper() {
  local jq_path config_path
  jq_path="$(command -v jq)"
  config_path="$(hindsight_integration::claude_code::_config_path)"
  jq -nr --arg jq_path "$jq_path" --arg config_path "$config_path" \
    --arg mcp_path "$_HINDSIGHT_CLAUDE_CODE_MCP_PATH" \
    --arg filter '(.hindsightApiUrl | rtrimstr("/") + $mcp_path) as $mcp_base_url
      | if env.CLAUDE_CODE_MCP_SERVER_URL | startswith($mcp_base_url)
        then {Authorization: ("Bearer " + .hindsightApiToken)}
        else {}
        end' \
    '[$jq_path, "-c", "--arg", "mcp_path", $mcp_path, $filter, $config_path] | @sh'
}

# `claude mcp get` also finds servers registered only for the directory it runs in,
# which don't count here.
hindsight_integration::claude_code::_mcp_server_present() {
  ( cd / && claude mcp get "hindsight-$1" ) >/dev/null 2>&1
}

hindsight_integration::claude_code::_config_path() {
  printf '%s/.hindsight/claude-code.json\n' "$HOME"
}
