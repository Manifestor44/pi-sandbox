# Keep the CodeXCI dialogue role in a separate Work Online workspace

CodeXCI M3 needs a resumable terminal conversation alongside an uninterrupted development agent. Keep development in its existing Work Online workspace and give the dialogue role a separate Work Online workspace without a Git repository. This reuses the existing launcher and gives each role a separate writable workspace and Pi volume; the dialogue role signs in separately and uses a system prompt and tool flags at startup.

A different prompt, session ID, or Pi profile inside the development workspace would still expose the development checkout. Running two Work instances against that same workspace would also reuse its Work volume and is outside the supported workflow. Using Strict Mode for the dialogue role would instead tie its Pi state to Strict's shared runtime. Two distinct Work Online workspaces let both roles run at once without either trade-off.

The dialogue transcript and OAuth state live in the Pi volume keyed to the canonical dialogue workspace path. Keep that path stable. The existing read-only shared resources are not private state, and the CLI role is not the isolation boundary. See the [startup and host acceptance record](../codexci-dialog.md).
