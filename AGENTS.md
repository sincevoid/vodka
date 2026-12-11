# VODKA

Otimizar FPS, estabilidade e fidelidade no PC do João (Windows x64, RTX 4070 Ti SUPER). Enquanto ele testa, não rode comandos nem altere arquivos.

## Git e T3 Code

- Trabalhe na branch ou worktree pedida, independentemente do agente. Confira `git worktree list` e `git status -sb` antes de editar. Se os alvos divergirem, esclareça antes de trocar.
- Se a branch já estiver aberta, use a pasta indicada pelo Git. Para trabalho sequencial, pode trocar de branch numa pasta livre e limpa. Preserve alterações locais e não troque a branch de outra sessão ativa.
- Para trabalho paralelo, use worktrees separadas. A principal fica em `V:\Projetos\vodka` e as auxiliares em `V:\Worktrees\vodka\<tarefa>`. O T3 pode usar outro caminho. Confira a base pedida e os commits locais necessários. Não force checkout, mova vínculos do T3 ou publique sem pedido.
- Em worktree nova deste PC, rode `V:\vodka-dev\scripts\setup-worktree.ps1` na raiz antes do Cargo. As dependências usam o cache da principal. Cada worktree mantém seus artefatos locais isolados. Não copie a configuração local de outra pasta nem limpe o cache compartilhado.

## Testes e cache

- `cargo test --workspace` cobre lógica. Renderização, pipelines, timing e HLE exigem teste no jogo. Informe o que validou e deixe o teste em jogo com João se não puder realizá-lo. Use `std::env::temp_dir()` nos testes.
- Os botões do T3 executam builds do catálogo em `V:\vodka-dev\builds`, sem recompilar a branch aberta. Confira a variante e o SHA-256 do executável no relatório antes de atribuir resultados a uma mudança.
- Use `V:\vodka-dev\scripts\profile-run.ps1 -Variant <variante>` e `LARP_CACHE_DIR=V:\vodka-dev\cache` para testes. Compartilhe shaders e blobs compatíveis, preserve o índice por variante e mantenha o cache da instalação original separado.
- Alterações em `crates/larp-shader` ou `crates/larp-gpu/src/shader_cache.rs` podem invalidar todas as traduções. Avise no resumo. O manifesto depende do executável e do runtime D3D12. Use `LARP_PIPELINE_EXE_ID` fixo só com descrições equivalentes. Após mudar pipelines, root signatures ou tradutor, rode uma vez com `-FreshPipelines`.

## Release

Mantenha versões do launcher e `CHANGELOG.md` alinhadas. Use `scripts/build-release.ps1` com checkout limpo e reserve `-AllowDirty` para testes locais. Não distribua jogo, código do jogo, saves, caches ou SDKs proprietários. Runtimes novos seguem o download com SHA-256 fixado em `scripts/get-runtimes.ps1` e no launcher.
