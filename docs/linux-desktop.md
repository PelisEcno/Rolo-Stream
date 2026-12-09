# Linux Desktop Bundle

Build the self-contained Linux bundle with:

```bash
bash tool/build_linux_bundle.sh
```

The first build fetches MediaFlow Proxy Light if its source checkout is missing. Flutter's Linux build compiles the proxy and places `mediaflow-proxy-light` beside `rolostream` in `build/linux/x64/release/bundle/`. RoloStream starts the sidecar on `127.0.0.1:8888` and stops the process when the app closes. The end user's machine does not need Rust or a separately installed proxy.

To create the release archive:

```bash
bash tool/package_linux_release.sh
```

Distribute the resulting `build/linux/x64/release/rolostream-linux-x86_64.tar.gz` and its `.sha256` checksum, not just the `rolostream` executable. The archive contains the app, sidecar, RoloStream SVG icon and MediaFlow MIT license.

After a GitHub release is published, Linux users can install it with one command:

```bash
curl -fsSL https://github.com/PelisEcno/Rolo-Stream/releases/latest/download/install_linux.sh | bash
```

The installer places the app under `~/.local/opt/rolostream`, registers an icon and launcher under `~/.local/share`, and does not require `sudo`. The app appears in the desktop applications menu. The build machine needs Flutter's Linux desktop dependencies, Rust/Cargo and network access on the first build; the installed machine only needs the normal Flutter/GTK runtime dependencies for its distribution.