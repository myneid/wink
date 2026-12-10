#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
node Tests/SpotifyDefaultsChecks.cjs
node Tests/SpotifyBrowsingChecks.cjs
CHECK_DIR=$(mktemp -d /tmp/wink-plugin-checks.XXXXXX)
export WINK_TEST_PLUGINS_DIR="$CHECK_DIR/profile/Plugins"
mkdir -p "$WINK_TEST_PLUGINS_DIR"
swiftc Sources/PluginPackage.swift Tests/OfficialPackageChecks/main.swift -o "$CHECK_DIR/signed-packages"
"$CHECK_DIR/signed-packages" plugins/catalog.json
swiftc -D WINK_TESTING Sources/DatabaseURL.swift Tests/DatabaseURLChecks.swift -o "$CHECK_DIR/database-url"
# SQLite always; MySQL only when WINK_TEST_MYSQL=host:port is set (and WINK_TEST_SSH=alias for tunnels),
# PostgreSQL only when WINK_TEST_POSTGRES=host:port is set.
swiftc -D WINK_TESTING -parse-as-library Sources/PluginPackage.swift Sources/DatabaseURL.swift Sources/MySQLClient.swift Sources/PostgresClient.swift Sources/SQLiteClient.swift Sources/DatabaseBridge.swift Sources/DatabaseWorkbench.swift Tests/DatabaseWorkbenchChecks.swift -o "$CHECK_DIR/database-bridge"
"$CHECK_DIR/database-bridge"
"$CHECK_DIR/database-url"
swiftc -D WINK_TESTING Sources/PluginPackage.swift Tests/PluginPackageChecks.swift -o "$CHECK_DIR/packages"
"$CHECK_DIR/packages"
swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/PluginInstaller.swift Tests/PluginInstallerChecks.swift -o "$CHECK_DIR/installer"
"$CHECK_DIR/installer"
swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/PluginInstaller.swift Sources/Plugins.swift Sources/SpotifyService.swift Sources/DatabaseURL.swift Sources/MySQLClient.swift Sources/PostgresClient.swift Sources/SQLiteClient.swift Sources/DatabaseBridge.swift Sources/DatabaseWorkbench.swift Tests/PluginWebViewChecks/main.swift -o "$CHECK_DIR/webview"
"$CHECK_DIR/webview" "$PWD/Resources/Plugins/org.blink.demo"
swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/SpotifyService.swift Tests/SpotifyChecks.swift -o "$CHECK_DIR/spotify"
"$CHECK_DIR/spotify"
mkdir -p "$CHECK_DIR/SpotifyChecks.app/Contents/MacOS" "$CHECK_DIR/SpotifyChecks.app/Contents/Resources"
cp -R Resources/Plugins/org.blink.apps "$CHECK_DIR/SpotifyChecks.app/Contents/Resources/AppManager"
cp Tests/fixtures/SpotifyRelease-0.4.2.cms "$CHECK_DIR/profile/SpotifyRelease.cms"
swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/PluginInstaller.swift Sources/Plugins.swift Sources/SpotifyService.swift Sources/DatabaseURL.swift Sources/MySQLClient.swift Sources/PostgresClient.swift Sources/SQLiteClient.swift Sources/DatabaseBridge.swift Sources/DatabaseWorkbench.swift Tests/SpotifyWebViewChecks/main.swift -o "$CHECK_DIR/SpotifyChecks.app/Contents/MacOS/SpotifyChecks"
"$CHECK_DIR/SpotifyChecks.app/Contents/MacOS/SpotifyChecks"
export WINK_TEST_PLUGINS_DIR="$CHECK_DIR/clean-profile/Plugins"
mkdir -p "$WINK_TEST_PLUGINS_DIR"
echo "Check binaries retained at $CHECK_DIR"

swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/PluginInstaller.swift Sources/Plugins.swift Sources/SpotifyService.swift Sources/DatabaseURL.swift Sources/MySQLClient.swift Sources/PostgresClient.swift Sources/SQLiteClient.swift Sources/DatabaseBridge.swift Sources/DatabaseWorkbench.swift Tests/AppsWebViewChecks/main.swift -o "$CHECK_DIR/SpotifyChecks.app/Contents/MacOS/SpotifyChecks"
"$CHECK_DIR/SpotifyChecks.app/Contents/MacOS/SpotifyChecks"

swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/PluginInstaller.swift Sources/Plugins.swift Sources/SpotifyService.swift Sources/DatabaseURL.swift Sources/MySQLClient.swift Sources/PostgresClient.swift Sources/SQLiteClient.swift Sources/DatabaseBridge.swift Sources/DatabaseWorkbench.swift Tests/TUIWebViewChecks/main.swift -o "$CHECK_DIR/tui"
"$CHECK_DIR/tui" "$PWD/examples/hterm-tui"

swiftc Tests/KittyEraseChecks/main.swift -o "$CHECK_DIR/kitty-erase"
"$CHECK_DIR/kitty-erase" "$PWD/Resources"

# Database Workbench in a real plugin window; needs WINK_TEST_MYSQL and a checkout of the app.
swiftc -D WINK_TESTING Sources/PluginPackage.swift Sources/PluginInstaller.swift Sources/Plugins.swift Sources/SpotifyService.swift Sources/DatabaseURL.swift Sources/MySQLClient.swift Sources/PostgresClient.swift Sources/SQLiteClient.swift Sources/DatabaseBridge.swift Sources/DatabaseWorkbench.swift Tests/DatabaseWebViewChecks/main.swift -o "$CHECK_DIR/database-webview"
"$CHECK_DIR/database-webview" "${WINK_DATABASE_APP:-$PWD/../wink-database}"
