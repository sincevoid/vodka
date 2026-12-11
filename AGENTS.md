# VODKA LAUNCHER

VODKA (by skuza) is a high-performance standalone Windows x64 fork of larp, an Xbox Series compatibility layer. It runs the title from a copy you supply and focuses on pushing rendered frame rates, VRAM stability, and effortless PC setup.

## SOBRE:

Um fork do projeto original VODKA com o intuito de melhorar o projeto original, otimizar, aumentar a estabilidade, fps, fidelidade gráfica e etc.
Foco no meu PC e na minha CONFIG, não precisa ser generalizado.
Não executar ou fazer mudanças enquanto eu estou testando.

## Verifying a change

`cargo test --workspace` covers pure logic only (shader translation, formats, patches); nothing in it touches the GPU or the title. A change to rendering, pipelines, timing or HLE behaviour is verified only by running the title, which needs the user's own game copy and an NVIDIA RTX card. Say which of the two you did, and hand the in-game check to the user when you could not run it.

Tests write scratch files through `std::env::temp_dir()`, because Windows is the only target and has no `/tmp`.

## Cache cost of a build

The layer's on-disk cache has two layers with different keys, and a careless edit throws away hours of user compile time:

- Shader translations are keyed by the source of `crates/larp-shader` and `crates/larp-gpu/src/shader_cache.rs` (whitespace-normalized). Editing either re-translates every shader on the next launch, so keep those edits deliberate and say in the change summary that they invalidate the cache.
- The warm manifest, which lets a start skip describing the ~100k pipelines already on disk, is keyed by the hash of the whole `vodka.exe` file plus the path and bytes of the loaded D3D12 runtime (`crates/larp-gpu/src/pipeline/manifest.rs`, `Parts`). Every rebuilt exe, or the same exe in another folder, loses it and goes through the long pipeline bar again. When testing a dev build, point `LARP_CACHE_DIR` at a cache separate from the user's installed launcher, so dev runs do not fill the real cache with blobs no release will read.
- `LARP_PIPELINE_EXE_ID=<fixed text>` replaces the exe hash in that key so dev rebuilds keep the manifest. It is only valid while the change leaves pipeline descriptions alone; after touching pipelines, root signatures or the translator, run once without it. The user's dev install is `V:\vodka-dev`, measured with `scripts/profile-run.ps1`, which sets the variable by default (`-FreshPipelines` leaves it out).

## Release packaging

`scripts/build-release.ps1` refuses a dirty checkout and launcher/CHANGELOG versions that disagree, because v0.4.14 shipped a stale `vodka.exe`. Bump the version in the launcher manifests and `CHANGELOG.md` together; pass `-AllowDirty` only for local test builds.

The repository and release ZIP carry no game files, game code, saves, caches or proprietary SDK binaries; runtimes are downloaded with pinned SHA-256 by `scripts/get-runtimes.ps1` and the launcher. A new runtime goes through that same pinned download.
