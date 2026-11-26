# Contributor notes

Keep the production logic in `macosdragfix.swift`, using only system frameworks. Build the signed Apple Silicon executable with `make`, run `make test`, and validate the release archive with `make package`. The checkout contains source. Release binaries are built by CI.

The mouse event tap is attached to the main run loop. It must pass down/up and clicks through, reserve resize regions, and defer all Accessibility IPC and config reads to workers. CG and AX use the same global, top-left coordinates in logical points. Workers may only act on the current gesture. An incomplete Chrome scan, interactive ancestor, or stale classification yields to native input.

Keep the original per-app config and CLI/environment options compatible. Only explicit install or enable may record the current OS build. A missing or mismatched build must exit before creating an event tap and must never trigger launchd respawn. The release workflow publishes only from version tags on this personal fork.

See README for physical acceptance tests. CI cannot verify Accessibility grants or physical mouse behavior.
