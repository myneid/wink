# Official Wink plugins

Wink reads `plugins/catalog.json` on `main`. Catalog entries describe available downloads, not installation or authority. Keep package contents outside the app's Resources. Only signed snapshots matching the pinned publisher, catalog ID and version belong here. The app manager itself is host UI, not an installable plugin.

For a new release, increment the plugin manifest version and explicitly enumerate runtime assets. Example from the Wink repository root (set SOURCE to the directory containing the plugin manifest):

```sh
swift tools/sign-plugin.swift "$SOURCE" plugins/packages/org.blink.browser-0.1.1.cms \
  manifest.json index.html style.css app.js
```

The tool selects the Developer ID identity by its certificate SHA-256, not its nickname. Use a new filename for each version. Do not sign development tools, test data, or private files. Database Workbench also needs editor.js, grid.js, sql.js and LICENSE; its initial package is from myneid/wink-database commit 043fc10adf7a8bd4ab2584e64d5046073655ea41. Spotify publishes its own CMS through myneid/wink-spotify releases; link the **versioned** asset, not latest.

Add or update the catalog row with the manifest ID, display name, exact version and HTTPS URL. For this repository use the raw GitHub main URL with the versioned filename (not a GitHub HTML blob URL). Before publishing, test the signed snapshot using the host verifier and reject both a modified snapshot and a mismatched ID/version. Publish the catalog and assets together, or publish an external release before referencing it. Installed plugins must not depend on catalog availability to start.
