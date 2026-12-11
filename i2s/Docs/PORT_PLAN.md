# i2s 1:1 port plan (owner directive 2026-12-09)

Source of truth: `~/meimei/macOS` (+ `~/meimei/Core`), READ-ONLY, the latest pre-Polymer i2s. Port its SwiftUI
files line by line: same constants, spacing, colours, strings, behaviours, shortcuts, menus, defaults. Do not
design from reference PNGs; PNGs (`Tests/Reference`, main-default for brightness) are only the check.
The owner's real setup (default look to match): album-cover-derived theme (accent + tinted blurred cover
backdrop over the whole window), left column = lyrics panel above the sidebar, middle = table, right = big
cover + now playing + profile + playlists, glass panes, 1px lines.
Performance is a first-class requirement: no per-frame allocation, redraw only damage, cached covers/text,
virtualised lists, `--self-test perf` limits never loosened; measure headless.
Every element: id + `.customizable` + right-click menu (Customize is the signature feature).

## Waves (2 agents at a time; each ends with tree building, all self-tests + `polymer check app.purity`, handoff lines)
1. THEME (owner 2026-12-09: the old skins are DROPPED; no ThemeCatalog/SkinRules/ThemeGenerator/CustomTheme/Palettes, no skin picker; one default look + cover-derived accent/backdrop; a new theme creator will live inside the Customize menu, built on a plain serialisable Theme model): Theme/Theme, AlbumTheme (cover-derived palette), Typography, AppSettings; Core SettingsData; Glass.swift, WindowChrome, MainWindowView pane layout (PaneLayouts), AppDialog.
2. LIBRARY UI: TrackTableView (on PolymerTable), LibraryHeaderView, LibraryChrome, CollectionRailView, SidebarView + SmartPlaylistEditor, StatusBar, ArtworkView/ArtworkStore.
3. PLAYER: PlayerBarView, NowPlayingPanelView, LyricsPanelView (+LyricsFinder local .lrc), Spectrum/SpectrumView, Up Next, mini + EQ (built, review vs EqualizerView 995 lines).
4. PAGES: LibraryPages (albums/artists/liked), AlbumDetail, ArtistGridView, ProfilePage, PageParts; ListenHistory logic (no seal), ProfileStats.
5. OVERLAYS: CommandPaletteView, SettingsView (+Components, Previews, IconSettings, FontMenu (ThemeGeneratorSheet is replaced by the new theme creator in Customize), CustomColorPicker), Customize editor parity (Inspector 754, Overlay 775, Store 416, PaneResize).
6. LIBRARY MGMT: LibraryManagerView, MetadataPage/Sheets/Editor, DuplicateReviewView, MetadataWriter (tags), Duplicates, MetadataTools.
7. DOWNLOADS UI on the fake network (S) and Core port leftovers (B: Playlist, SmartPlaylist, LibraryRules, Options, IconPackTables/IconRoles, CustomizeData) with the 114 core checks.
Phase 2 (not now): networking, Soulseek, online metadata, crypto seal.
