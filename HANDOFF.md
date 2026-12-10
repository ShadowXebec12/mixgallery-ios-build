# Mix Gallery iOS App: Handoff

Last updated: 2026-11-07 (sort + mix id round, IPA 67264fc)

## 2026-12-09 - #109 Refs tab crash (branch fix/107-round, 7189158, IPA 7189158, CI run 48447522108)
- Crash (MixGallery-2026-12-09-200537.ips, phone on 85ecb6f, iOS 26.5.1): UIKit assertion after 100-deep `UICollectionView _updateVisibleCellsNow` recursion = endless relayout of the Form row holding the ref grid (LazyVGrid inside a Form row changes height as tiles appear; worst after Show all, 335 live refs).
- Fix: `GenRefGrid` (Sources/GenRefs.swift) lays tiles out as fixed rows of 5 (VStack of HStacks), no LazyVGrid.
- Test: mock /gen_refs now 335 refs (2 dead paths -> 404, some with no char); `Issue109UITests.test109a_RefsShowAll` (`[uitest109]`: open Refs, Show all, scroll, hold a far ref, filter) + test100a pass. The simulator did NOT reproduce the crash on the old code (run 48447332040), so the fix is NOT phone-verified.
- Old IPA `past versions\MixGallery 0.9 9e7752f.ipa`. Build repo set private again.
- Side note: live /gen_refs lists 2 refs whose files are gone (Temp\regen_phone_y6a_2kdz.png, character VTs\image0.jpg).

## 2026-12-01 - round 107: labels in chip grids, randomizer / mix card / edit in prompt info, pins, hide by label type, character picker tabs (branch fix/107-round, 9e7752f, CI run 46720975096)
Plain summary: every item of the round 107 checklist is coded. Prompt edits, pins and character lists live in the gallery only.
- #107 labels: GridVC redraws same rows with changed labels in grouped grids; viewer and label page send adds / removes; a label the server refuses no longer shows as applied (labels are tried one by one). Cause seen in the log: Nov 30 18:55 "buttjob grinding humping" was unknown, "bimbo lips" sent with it was dropped.
- Prompt info: Actual / Random per section + All, Mix card link, Edit with Original / Edited switch (PromptEdit.swift). Imports and char gen dev + v5 use the edit. Web gallery and Immich still show the original.
- #106: Pin to top per album / pose label view (by hash or file id). Grouped sorts show a "Pinned" header, others only a badge. Hide after labeling by label type (Settings + Filters > Hide). Unlabeled / Untagged views still drop labeled images themselves.
- Filters: one Hide menu, Clear fixed at 110 wide.
- #17 picker: tabs Recent, Favorites, Refs, Genned, Danbooru, Database, Waifulist, Clips (order in Settings > Order), s: series search, hold = v3 / v4.5 style, A-Z rail, wide ref thumb fix.
- Server: gallery 5dd0ea4 LIVE on 8899. "Character lists warmed at startup" is committed, live after the next restart (until then the first open of own lists takes 10-13 s after a restart).
- Verified: server live + module tests on synthetic PNGs. Simulator run 1 (d302f00): whole app compiled, pins and Filters passed; 5 tests failed from test mistakes (below the fold, wrong text box, tap too early, old count text), fixed in 9e7752f.
- IPA 9e7752f (run 46720975096) is in ios apps. UI tests (run 46729565960, same app code): all #107 checks, pins, Filters and the Jobs picker pass. The label-in-chip-grid test fails on 7e004ed (run 46729574170) and passes here.
- Open: in the simulator the viewer ... menu does not open in a viewer opened from a mix chip grid; same on 7e004ed, so not from this round, cause unknown (test107f). test87f fails only because its new scroll rule goes past the row. Not on a phone yet.

## 2026-12-01 - round 107 checklist (branch fix/107-round = 7e004ed + fix/106-round; ALL CODED, see above)
Plain summary: every open item of #106, #107 and #17, checked against both handoffs, branches and past sessions before building.
Already done, not to be redone:
- Unlabeled thumbs slow / blank (#106 comment 3): diagnosed 2026-11-29 (session "Gallery worktree performance with large albums": 38,307 of 38,316 thumbs of that album exist, cause = app tiles not refilled). Fix b2a976c is in IPA 7e004ed. The owner's phone screenshot of 2026-12-01 has no Hide moved pill = an older build. Re-check on 7e004ed first. Cold first page 1.6-2.5 s, 0.03-0.04 s when repeated (PC localhost).
- Fix / Body menu order (#106 comment 2): e885b60, in IPA 7e004ed.
- Filters label picks / style labels: 09fb794, 7d26319, in this branch, in no IPA yet.
- Randomizer data for #107: /prompt section_random LIVE (ddb65b9, 31416b3). Only the app toggle is missing.
To build (owner said "do all" 2026-12-01, mockups approved):
- [x] #107 labels from single view not shown in mix / prompt chip grids: GridVC.apply has no redraw for same rows with changed labels when grouped (non fixedSections); toggleLabel and ImageTools post imagesLabeled without adds / removes; applyLabels marks refused labels as applied. From code, not reproduced.
- [x] #107 Actual / Randomizer toggle per section + All
- [x] #107 Mix card button in the Artist mix header
- [x] Prompt edit + Original / Edited toggle. Stored in the gallery only (by signed_hash), never in an image file or XMP; imports and char gen dev + v5 use it
- [x] #106 pin to top per album / pose label view (by hash or file id, never filename)
- [x] #106 hide after labeling by label type (label_groups.txt tabs)
- [x] Filters: one Hide button (Posed, Moved, After labeling, Which label types); Clear button missing on the phone
- [x] #17 character picker. Earlier spec below ("UI rework plans", /charlist, never built) + 2026-12-01: tabs Refs, Favorites, Genned (most used first), Danbooru, Database html, Waifulist, Clips; order in Settings > Order; s: series search (gallery char_series + aliases first); hold = v4.5 / v3 style; wide ref thumb covers its name. Formats are known now: char_gen_settings.html v4.5 `1.6::tag, series::`, v3 `{{{tag,series}}` (one } short there, app uses three)
- [x] One IPA (9e7752f, built 2026-12-01)

## 2026-11-29 (later) - Filters sheet label picks filter the pose drawer grid (app fix/106-round + gallery LIVE 8899, NO IPA yet)
Plain summary: ticking or excluding a label in a pose drawer's Filters sheet now narrows its grid (picks are always AND). Before, included labels were dropped by the app and the server, and label excludes did nothing on V3 rows.
- App: Source.swift ptKeys sends "label". Server: `_pt_labels` + `_pt_filtered` (gallery_server.py) use the V3 / V5 label maps for those rows. /pose_base_imgs, /posetag_imgs and /facets?source=posetag; the web drawer gets the V3 exclude fix too.
- Verified live: include + exclude = total, and /facets total = grid: v4.5 doggystyle 7969 + 9786 = 17755, v3 frontal 2013 + 2605, v5 95 + 823, all 10588 + 20122. Handles flat (212-226). Swift NOT compiled.
- Still open: sheet counts come from the search index, not the grid's rows (V5 boy and girl frontal 808 vs 204); top row pills wrap mid-word.

## 2026-11-29 - Filters sheet: style labels under "Not in this view" (branch fix/106-round, app only, NO IPA yet)
Plain summary: style labels (plus char ref / Vibe transfer, flagged as styles by the server) now list under "In this view"; yamathegod style now shows in Ungrouped. Pose drawer views and albums.
- Cause: `labelCounts` (FilterSheet, DrawerFilters) removed every `facets.styles` key, a leftover from the old separate Style tab. label_groups.txt has its own Style tab, so those labels counted as 0 there. Now removed only when label_groups has no Style tab.
- Verified: old vs new grouping logic replayed against live 8899. Swift NOT compiled.
- Still open: drawer counts come from the search index, not the grid's rows (V5 boy and girl frontal 808 vs 204); top row pills wrap mid-word.

## 2026-11-29 - round 106 (branch fix/106-round, app e885b60 + peer 8543c77 merged, gallery 2293453 LIVE 8899; CI run 46280383006; NOT phone-tested)
Plain summary:
- Wrong thumbs after a sort change: tiles the grid had prepared just off screen kept the old order's image. GridVC refills every tile in willDisplay (b2a976c).
- Holding a ref in Generate > Refs previewed the whole ref grid (Form row). Now a preview of just that ref (`GenRefPreview`).
- Dates (Filters + drawer filters): calendar pickers with presets, no typing (`DateRangeSection`, `CompactDateField` in Round106.swift).
- Back arrow hold: pushed grids get their own back Menu (views opened from it + Recent views from AlbumHistory); root back menu also lists Recent views. Swipe back kept by `SwipeBackEnabler`.
- Double tap = Zoom in/out (Settings > Gestures, existing action) now zooms where the finger tapped.
- #84: grid long press = big preview (`BigPreviewVC`, thumb then full image) + a compact label row on top (repeat last label + the first 4 Long press labels). Viewer: hold a filmstrip thumb and drag = select that run.
- File info: NAI gens source path (by signed_hash), other hardlinks, notes; Copy NAI gens path.
- Selection More: Note (sheet: search / add notes, remove from these images) and Move on PC (F-key AHK folders, source file only, confirm + Undo). Both start in More (migration `mig106_pill` for customised pill bars); order in Settings > Order > Selection pill buttons.
- Settings > Order > Fix menu labels / Body menu labels: drag order + hide (`MenuOrder`, phone only).
- Filters: Hide moved chip (server hidemoved=1). Search tab: Notes list + "Note contains" row.
- Wiki: version chips (v4.5 / V5 / V3); album = its pose labels with Framing / Secondary sublabels (expand / collapse); each label (or label + sublabel) has its own page: tags per section counted over that label's images, tap = images, copy icon = copy, Open all. Old album page kept as "Whole album page" (`WikiPoses.swift`).
- Label sheet: typing `#album` lists albums, then every Pose / Framing / Secondary combo used in that album (with counts) + its single pose labels; v4.5 / V5 / V3 switch.
Server (gallery 2293453, new `mg106.py`): /notes_all /notes_for /notes_set /note_paths (notes.sqlite, key = signed_hash or NTFS file id), /mg_fileinfo, /gallery_move + /gallery_move_undo (source only via hash db + moved_sources.json), hidemoved filter, /wiki_tree /wiki_label_tags /wiki_label_paths, /pose_combos /pose_combo_albums. Mock server has all of them.
Verified: server routes on a test copy and live 8899 (read-only; Move only as dry run, notes only on a scratchpad db). Swift: CI only.
Not done (#84 leftovers): mix chip view actions (open mix card / edit note / fav), stale label purge, refresh crash (no repro). Immich fork notes: waiting on scope.

## 2026-11-26 - tab bar regression + #100-105 (branch fix/93-96, IPA 85ecb6f, CI run 45868606822, NOT phone-tested; old IPA `past versions\MixGallery 0.9 44d2858.ipa`)
Plain summary:
- Regression review vs 0ba0a47: since #90 the 6-tab bar was drawn OVER the tabs, so the selection pill sat under it (7e5ac80's measured padding did not fix it). Now the tabs end where the bar starts (VStack). Also: hidden tabs stay mounted, so API.v5 is put back per tab on a switch (`TabGridVersion`). Test90h proves pill and grid end above the bar.
- #100 Generate page Refs tab (char refs + vibes + reference settings); Basic shows what is picked + Pick. Ref tiles framed to their cell (wide refs spilled over neighbours). Hold a ref = Copy to PC clip / Copy + paste + Alt+C (`/copyimage`, keys c).
- #101 mix cards: last list per version kept on disk and shown at once, list and covers load side by side; v4.5 card / "Every image with this mix" open the search across all albums (mix filter, aliases) instead of /idsearch (pose-album images only, many cards showed 0). Server side: stale ids swapped, dead cards hidden, gzip, covers prebuilt (FABLE_HANDOFF 2026-11-26).
- #102 server only: paste without the NovelAI check.
- #103 viewer: label list = server list + this viewer's pending changes (a label saved before the full list loaded used to leave only the new labels). Main cause was the server (album hardlink names), fixed there.
- #104 x on a filter chip in an Unlabeled album clears it for good (UnlabeledTab takes the chip change back into its picks); the x also updates "Keep filters when switching albums".
- #105 server only: prompt chip F ids searchable, app pose drawer without WD guesses.
Tests: CI runs 45863793024 / 45868606822: test104, 90h, 90a-e, 90g, 84a-d, 84f-h, 87f, 87m, 08 pass; 100a passes all checks (Pick, hold menu, /copyimage keys c), tile layout checked on its screenshot.
Already failing on the shipped 44d2858 (baseline run 45863725276, same errors, NOT from this round): 84e_LabelBadges, 90f_GenerateSheet (expects old "Again" text), test04 (count text), S3 (taps the closed drawer's prone bone row).
Not done: re-tapping the active tab no longer pops to its root (system TabView did); pill order clip/more swapped since #93.







## 2026-11-26 - Prompt sheet Male: one Copy per subgroup line (branch fix/93-96, IPA 44d2858, CI run 45852322398, NOT phone-tested; old IPA `past versions\MixGallery 0.9 7e5ac80.ipa`)
- PromptSheet.swift: the Male section shows each line (subgroup) with its own Copy. Server (gallery LIVE 8899) now sends one male section: male char boxes + base male tags, one line per subgroup. Girl box tags go into body/clothes/face/etc, one block per box.

## 2026-11-23 - char ref thumbs, Ref groups, selection bar above tabs (branch fix/93-96, IPA 7e5ac80, CI run 45258573610, NOT phone-tested; old IPA `past versions\MixGallery 0.9 2d7a44a.ipa`)
Plain summary:
- Website gens show up to 2 char ref thumbs above the stars, with the rest behind +N. Tap opens the ref. `Ref R...` chips open every gen with that ref + character, with All / Only this ref / + other ref filters.
- The selection bar now measures the tab bar's position and stays above it.
Details: `Sources\RefGroups.swift`, `Sources\ViewerVC.swift`, `Sources\SourceView.swift`, `Sources\MixGalleryApp.swift`. Server routes: see FABLE_HANDOFF 2026-11-23.
Verified: CI compile and live routes. NOT checked on a phone. Older gens need the separate screenshot ref matching (not started).

## 2026-11-22 - #99 stars in every grid, #97 Chars filter never empty in pose drawer (branch fix/93-96, app + IPA 2d7a44a, CI run 45056627337, gallery 41657ec LIVE, build only, NOT phone-tested; includes last 2 labels above Pinned; old IPA `past versions\MixGallery 0.9 e365446.ipa`; Immich IPA on hold by request)
Plain summary:
- #99: grids only drew stars in Unlabeled albums, now every grid does (above the label caption). The server also finds a rating saved in an XMP sidecar on another hardlink of the same file (NTFS file id).
- #97: 5 of 301 pose drawer views had images missing from the search index, so Chars was empty. Those views now count from the drawer's own rows (`/facets?source=posetag&base=1`).

Details:
- `Sources\SourceView.swift` (starBadges), `Sources\GridVC.swift` (star position), `Sources\Source.swift` (fetchFacets fallback). Server: see FABLE_HANDOFF 2026-11-22.
- Verified on live read-only routes: Ushiwakamaru image now 5 stars, all 301 views have Chars, slowest facets 2.46 s (first cold load), drawer pages 0.01-0.04 s warm. No /rate calls were made.
- Known edge: clearing a star on a non-Unlabeled path does not clear a sidecar rating on another hardlink, so the star can come back.

## 2026-11-22 - Label sheet: last 2 labels above Pinned (branch fix/93-96, app 737232c, NOT in an IPA yet)
Plain summary:
- Recent tab now opens with a "Last used" section above Pinned: the 2 newest labels, newest first. A combo counts as its separate labels. Those 2 no longer repeat under Recent labels.
- Swap for every label was already done in #93 (bfc6bf8). The "Swap pose" screenshot in the brief was the Immich fork, fixed there in immich-custom 993882b with the same Last used row.

Details:
- `Sources\LabelSheet.swift`: `LabelHistory.lastUsed(n)`, used in `recent`.
- Immich: `mobile\lib\custom\label_sheet.dart`, branch custom. Its 5 label sheet tests pass and the analyzer is clean.
- NOT compiled yet on the Swift side (no Mac, compiles in the next CI build). IPAs held until #97 and #99 are done, one build per round.

## 2026-11-22 - #95 char ref + vibe picker, auto-suggest ref, Seed same/new/random, random i2i strength (branch fix/93-96, app e365446, IPA e365446)
Plain summary:
- Generate page, Basic tab: Char ref picker with thumbnails (the refs from the char gen settings page). Tap = use it on this gen, tap again = none, Refresh button reloads the list.
- Typing or picking a character that has refs shows "<name> has N char refs  Use". The match ignores word order, so "hinata hyuuga" finds "hyuuga hinata".
- Vibe picker lists the registered vibes next to "Use this image as vibe". None are registered yet, so it shows a hint.
- New Seed control in every mode: Same / New / Random (random = coin flip per image).
- i2i strength: Randomize toggle with From / To sliders, sent as "lo-hi" and re-rolled per image.

Details:
- New file `Sources\GenRefs.swift`. `Sources\Gen.swift`: GenOptions gets seedMode, randStrength, strengthLo/Hi, crefPath, vibePath. The picked ref is added to every gen body as cref=1 + cref_path.
- Commit e365446 on branch fix/93-96 (ShadowXebec12/mixgallery-ios). IPA `ios apps\MixGallery\MixGallery.ipa` = e365446 (CI run 44988290296, build only). Previous IPA moved to `past versions\MixGallery 0.9 c86a148.ipa`. Build repo set private again.
- Server side: gallery a7abc41 LIVE on 8899 (see FABLE_HANDOFF 2026-11-22). Char gen side: commit 3fb87b8 (see CONTEXT_nai_char_gen.md 2026-11-22).
- Verified: 37 isolated tests pass (both strength parsers, seed mapping, coin about 50%, /gen_refs build, /regen argument building with char gen stubbed). Live: /gen_refs 332 refs, thumb 200, arbitrary path 404.
- NOT checked on a phone. NO real gen was run, so the ref / vibe / seed path inside an actual gen is not proven.

## 2026-11-21 - #93, #94, #96 + Generate close/last settings (branch fix/93-96, IPA c86a148)
Plain summary:
- #96: the two big jump buttons are now ONE small arrow at the bottom right (matched to the HashPhotos recording): shows only after about a screen of scrolling or a fling, points the way you scroll (down = to end, up = to top), fades 1.5 s after. A touch that stops a moving grid never jumps; sideways range select needs a clearly sideways drag (2.5x) and never starts while the grid is still moving.
- #93: Swap (was Swap pose) lists every label on the images, pose ones first. View selected keeps the rows it opened with (labeling there no longer empties it when an image leaves the grid). Pill bar buttons: Settings > Order > Selection pill buttons (OrderList.pillBar); on = on the bar in that order, off = in More.
- #94: Add to Immich album (pick or type a new album) in the grid long press menu (OrderList.gridMenu `immich`, after Copy image) and the viewer ... menu (viewerMenu `immich`). Uses the existing /immich_albums_phone + /immich_add_paths.
- Generate: from the viewer the sheet sat open after Start (SwiftUI dismiss does nothing in a UIKit-presented host): GenSheet now takes onClose. GenOptions decodes tolerantly (missing fields = defaults), so last settings always prefill; GenOptions.last(v3:) falls back to Regen for a mode the version lacks; grid Gen hold menu always lists Use last settings.
- NOT done: #95 char ref / vibe picker with thumbnails, auto-suggest char ref, same seed / random seed / random strength controls. Mockup shown and waiting on the user's OK; it needs gallery /regen to pass cref_path / vibe_path and char gen dev + v5 _start_genimage to use them instead of the source path.
- Build: CI run 44975180957 (build only, no UI tests) on the temp public build repo, set private again. Old IPA `past versions\MixGallery 0.9 f5250e8.ipa`. NOT checked on a phone.
- Search bugs audit session (same round) changed only the server: gallery baeb703 LIVE 8899.

## 2026-11-20 - #90: search facets for every version, search toggles, group Select, 6 tabs, Generate prefill/autoclose/Count, drawer combos, wiki pose labels (branch fix/90-search-facets, IPA f5250e8)
Plain summary:
- Search facet chips (Male, Body, Series, Scene, ...) are no longer blank in V5 / V3.
- The Search top bar has two toggles: search as you type, hide chip rows.
- Group headers have Select.
- The bottom bar has six smaller tabs, including Mixes.
- Generate starts from the last options and closes on Start. It has a Count tab (Discord !count). The gen pill hold menu has "Again: last".
- The pose drawer nests full pose labels (oral cowboy shot, ...) under their pose group.
- The Wiki has a Pose labels tab for the album's pose group.
- Filters in a pose drawer view now count that view.

Details:
- Cause of the blank facets: `SearchCatalog` was keyed on v3 only. V5 used V3's album label list (/v3labels: 2 names in the mock, few live), V3/V5 had no series, and `groupList` dropped labels with 0 images.
  - Now one name list for every version: label_groups.txt + /labels + /chars + /series, loaded once.
  - Counts per version come from `/searchfacets?ver=45|v3|v5`, cached per version.
  - 0-count labels are listed, dimmed.
  - The Mix sheet uses the version's facet mixes.
  - The catalog reloads when V5 changes, not only V3.
- Toggles (SearchTab toolbar, @AppStorage `search_live_typing`, `search_hide_chips`):
  - Live typing runs 0.4 s after the last key (`.task(id: query)`, cancels the previous one).
  - An exact label / char / series name becomes that term; anything else = filename contains.
  - A dashed "Showing:" chip and the best matches to tap appear above the grid. Return adds the term. Provisional searches stay out of recents.
- Group Select (GridVC `AlbumHeader.select`, `onSelectGroup`): selects the group's flat index range, then `model.fill`s the pages not loaded yet. `batchGenOpts` fills too (label / PC clip already did).
- Tabs (MixGalleryApp `RootView`):
  - Own bar, because the system bar shows 5 and puts the rest under More. Tab tags 0-4 unchanged, Mixes = 5, Shortcut `mixes`.
  - Tabs are built on first visit and kept. Hidden tabs get opacity 0, no hits, no accessibility.
  - The bar hides while the keyboard is up.
  - JobsTab polls only while `router.tab == 2` (onAppear no longer fires on a switch).
  - Test ids: `tab-<Title>`; all `app.tabBars` refs were updated.
- Generate:
  - `GenSheet.init` fills `opts` from `GenOptions.last` when its mode exists for the version.
  - Start / Discord preset = toast + dismiss. #35's stay-open behavior is reversed, as asked.
  - New `GenCountTab` (GenTabs.swift) reads with `set name=rep2img value=""` and writes rep2img, repi2i, chainstrength, chainmix, chainfinalmix, chainfinalstrength. chainvibe goes to v4.5 only (v5 char gen has no chainvibe).
- Drawer: `PoseBase.combos`, rendered as `comboRow` (blue "pose" tag) before the framing / secondary sub-rows. Search finds nested combos and opens their row.
- Wiki: `AlbumWikiView` "Pose labels" tab from `/pose_group_labels`.
- Pose-view Filters: `fetchFacets(.posetag)` sends the drawer's tags as one /searchfacets expr (any = OR group, all = AND each, + sub). Scope all = the 3 versions summed. The view's pose labels are listed first.
- Server (gallery db53a4c, 584a8f7, LIVE 8899): V3/V5 star ratings by NTFS file id (ratings sit on collection hardlinks; never by filename); /pose_base combos; /pose_group_labels; DOpus label rename follow-up (plump/love handles -> body plump/love handles applied). See FABLE_HANDOFF.
- Tests: `Tests/UITests/Issue90UITests.swift` (`[uitest90]`, plus #89 and 87m).
  - Run 44806051697: 11 of 12 passed. 90f only failed on finding the stepper's + button; autoclose, prefill, "Again" and the Count tab itself passed.
  - The lookup is fixed in 26c1149; rerun 44808123838.
  - The mock gained /pose_base, /pose_group_labels, chargen `set`, and Male / Scene groups.
- IPA: `ios apps\MixGallery\MixGallery.ipa` = f5250e8 (app code = 75ee7f5; later commits are tests only). Old: `past versions\MixGallery 0.9 0ba0a47.ipa`. NOT checked on a phone.
- Not a rename: "Use for i2i" is the DOpus label "Use for i2i " (trailing space), untouched.

## 2026-11-19 (late night) - Viewer Copy to PC group + batch-gen merge (branch fix/89-search 0ba0a47, IPA 0ba0a47)
Plain summary: viewer ... > Copy to PC is a group: Copy image, Paste + Alt+C, Paste + Alt+M, Alt+I, Paste + Alt+M, Paste + Alt+I (the PC's ES paste cycler modes). Also includes the other session's fix/batch-gen-one-job (43bdc77, Gen on selection = one /regen_many job).
- App 31fa9e7 (`ViewerVC.swift` copyPC case + `pasteOnPC`): POST /copyimage {path, keys: c|mi|m|i}; toast says when NovelAI was not in front (copied, not pasted).
- Server gallery df558a8 LIVE 8899: `_nai_window_active` (foreground title has NovelAI, class Chrome_WidgetWin_1; no process calls), `_paste_with_keys_later` (Ctrl+V, 0.5 s, Alt+key; mi: 1.5 s, Ctrl+V, 0.5 s, Alt+I; stops if NovelAI leaves the front).
- Tested: window check against the real windows (NovelAI Brave windows match, other foreground does not), route alive. The actual paste + Alt keys into NovelAI NOT tested (would type into the live NovelAI page). CI run 44650021577 build only. Old IPA `past versions\MixGallery 0.9 9d1ef5a.ipa`. Build repo private. NOT checked on a phone.

## 2026-11-19 (night) - #89/#88 search fixed + every NAI gens image, Scope / Group chips (branch fix/89-search 9d1ef5a, IPA 9d1ef5a)
Plain summary: search works again (29c3700 and 57a9282 showed "The data couldn't be read..." on every search and on chip taps), search covers every NAI gens image but the excluded folders, Scope and Group chips, V5 facets filled, album Filters counts faster.
- Cause: /search sent `groups` as {"album","count","start"}; 29c3700 decoded `RowsResponse.groups` as [name, count] lists, so every /search page failed. `PGGroup` decodes both shapes and `RowsResponse` only requires `rows` now (46fe6c6). Server also sends lists (gallery c4677e3), so the old IPAs work again too.
- Search tab (818a219): Scope chip (`search_scope`: All imgs / Pose dirs only / Not in pose dirs -> `scope=`), Group chip (`search_group`: pose / character / mix -> `group=`; char + mix headers from page 0's group list via `poseGroupKey`/`PoseGroupStore`, collapsible like #87). Both remembered and saved in saved searches. Only /search and /searchfacets get them.
- #88 Filters slow: album counts come from `/searchfacets?album=` (index; 0.6 s warm vs 1.6 s cold /facets, also correct for V5 and the hide-everywhere presets), counts load side by side with the lists in FilterSheet and DrawerFilters. Hide posed keeps /facets.
- Tests (CI run 44645156611): Issue89UITests a-d + test84a + test87m pass (`[uitest89]`). Mock /search now sends the live shapes (group lists, every 7th row "not in pose dir", scope/group/album). The first run failed only on stale test ids (suggestion rows have no id, viewer char chip id is `viewer-chip-char-<name>`); old test09_GlobalSearch still uses the stale id (pre-existing failure, not fixed).
- Old IPA `past versions\MixGallery 0.9 57a9282.ipa`. Build repo private again. NOT checked on a phone.
- Still open: non-pose thumbs are built on first view (0.15-0.7 s each) until the owner OKs `/prebuild?start=1&nonpose=1` (95k thumbs, 2-3 h, below normal).

## 2026-11-19 (later) - View selected in the selection bar, duplicate label rows removed (branch feat/87-labels-jobs-dragselect 57a9282, IPA 57a9282)
Plain summary: "View selected (N)" is now the first item in the selection bar's More menu; the duplicate label rows the stale test server wrote are gone.
- Selection bar (`SourceView.swift` `moreMenu`): "View selected (N)" above "Play as slideshow", id `pill-view-selected`; `gridMenuAction("viewSelected")` now runs before the blank-row guard (the tapped row may not be fetched yet on a sparse grid) and fills the selected rows first.
- Duplicate label rows (gallery db, not code): stale test server 18899 had written ~2,160 duplicate rows Nov 18-19. Backup `00 image lists and prompts\backup\nai_gens_labels_20261119_before_dedupe.sqlite` (4.65 GB), then removed 3,110 extra `labels` rows + 2,726 extra `image_labels` rows. Distinct (image,label) pairs identical before and after (1,043,542), so no image lost a label. Script: scratchpad `dedupe_labels.py` (dry run by default, `--apply`, rolls back unless every image keeps every label).
- Tests: none for this round (owner asked to skip, near usage limit). CI run 44604854438 build only.
- Old IPA `past versions\MixGallery 0.9 29c3700.ipa`. NOT checked on a phone.

## 2026-11-19 (evening) - #87 round 2: tags sort groups, Undo in View menu, stuck retries, badges, scroll memory, View selected (branch feat/87-labels-jobs-dragselect 29c3700, IPA 29c3700)
Plain summary: tags sort groups are merged and collapsible, Undo moved to the View menu, stuck label changes clear themselves, Unlabeled albums show badges, each album keeps its scroll spot, new impaint/body labels land in their column, label search keeps the columns, long press > View selected.
- Tags sort (`pggroup=count`, gallery c64f066 + b79310b LIVE 8899): server merges look-alike groups by label set, biggest first, newest first inside, rows carry `pg`/`pgn`, page 0 carries `groups` [[header, size]]. App: `PGGroup`/`PoseGroupStore` (API.swift), `poseGroupKey` (Source.swift); grouped sort is sparse (loads by position); GridVC sections from the group list (`fixedSections`), headers pinned (`sectionHeadersPinToVisibleBounds`), tap = collapse/expand one group, right button = all; a toggle is one reloadData with the header kept in place (was per-item delete/insert, ~1 s on 10k). In-app toggle 9-39 ms on the 30k mock album.
- Undo: label sheet row gone (`onUndo` no longer passed); View menu "Undo ..." posts `.undoLabels` -> `undoAndReselect`. Grid "Labeled N · Undo" pill kept.
- Stuck retries: cause = retry timeout 60 s vs server DOpus wait 150 s. `LabelRetry.dropApplied()` asks `/imglabels_batch` before every retry and on every tick while stuck items exist, retry timeout 200 s.
- Badges: `/xalbum` rows carry `rl` (all real labels); `Row.badgeLabels`; `rl` kept in sync on label change / LabelSync.
- Scroll memory: anchor map was wiped at 41 views (now oldest-first trim, 300), restore gave up before page 0 (now waits), and the per-view key was JSON with random key order (now `.sortedKeys`). Existing saved spots/sorts are lost once (new keys).
- Label sheet: unlisted "impaint needed..." -> Inpaint, "body..." -> Body (`LabelGroups.autoGroup`); search keeps the column tabs, hits grouped by column, a tapped column narrows the search.
- Grid long press with a selection: "View selected (N)" -> viewer on only those rows (`Opened.only`, `selectedViewer`).
- Version shows the commit: CI adds `GitCommit` to Info.plist; Settings shows "0.9 (29c3700)".
- DOpus label sync (gallery f9c7599 LIVE): label_log lines go to memory + /labelchanges before the db write; db write 0.3 s lock wait, retried; only 8899 writes. A stale TEST server (18899, gallery_server_speedtest.py) also folded the log since 2026-11-18 19:18: db locks + ~2,160 duplicate label rows (Nov 18-19), removed 2026-11-19 (entry above). That test server was stopped.
- Tests: `Tests/UITests/Issue87UITests.swift` 14 tests (`[uitest87]`, `[uitest87jn]`, `[uitest87stress]`), all pass across runs 44596312047 + 44600912478. Old IPA `past versions\MixGallery 0.9 cda400e.ipa`. Build repo private. NOT checked on a phone.
- Still open: Settings screen listing stuck label changes with copyable paths (mockup shown, waiting for the owner's go).

## 2026-11-19 - Drag select, label sheet combo/undo, Jobs tab lists (branch feat/87-labels-jobs-dragselect cda400e, IPA cda400e, CI run 44548208639)
Plain summary: drag sideways on any image to start selecting; label sheet hold-Save saves a combo first, Undo brings the images back selected; Jobs tab shows the Discord bot's job lists.
- Grid (GridVC `rangePan`): a sideways drag that starts on an image turns selection on (no Select tap needed); `cv.panGestureRecognizer.require(toFail:)` the range pan. Vertical = scroll as before. Long press still = context menu.
- Label sheet (TabbedLabelSheet, shared by grid + viewer): Save is a `Menu` with primaryAction; hold = "Save as combo, then apply". Search shows matching saved / pinned / recent combos under "Combos". Grid only (`onUndo`): Undo row undoes the whole last action (`LabelOp.batch`, one Save = one undo step; the grid pill Undo now also undoes the whole action) and `GridModel.restore` puts rows hidden by Hide after labeling back, then selects them.
- Labels pill hold menu: 5 recent single labels, 5 recent combos, pinned combos.
- Smart combo folders: `ComboStore.addSmart` asks gallery `/pose_group_of` (pose-group-map.txt best group); exact-name folder reused, else made. Explicit "Ungrouped" untouched. Folders ass/reverse renamed to ass pinup / reverse cowgirl on the server.
- Jobs tab: "Running now" from `/jobs_live`, "Past jobs" from `/job_history` grouped v4.5 / v5 / v3, filter box, pin (phone UserDefaults `pinnedPastJobs`), hold = copy job name for /rerunjob. No rerun from the app (bot-only logic). Queued images: `JobQueue.models` (Model label, then view, then folder), one section + Send per model (v4.5 -> default/alt, v5 -> v5, v3 -> the picked account, no V3 route).
- Viewer ... > Labels and quick tags: Add a label grouped like the label sheet (tabs + subgroups, LabelOrder); was already current image only.
- Tests: `Tests/UITests/Issue87UITests.swift` (`[uitest87]`), 6/6 pass. Mock `/label_batch` changes were [label, path], real server sends [path, label]: fixed in the mock.
- Server: gallery c5a5997 LIVE 8899. Old IPA `past versions\MixGallery 0.9 266f52d.ipa`. Build repo private. NOT checked on a phone.
- Still open: app version still shows "0.9" without the commit (saved rule, not wired yet).

## 2026-11-18 - Pose label sort = DOpus Pose Group column (gallery 9debda6 LIVE 8899, app 266f52d IPA run 44460439700)
- `_pose_group_text()` ports pose-group-column.js (pose-group-map.txt + label_groups.txt): sort key + row field `pg`; app headers use `pg`. search_index SCHEMA 8 (poselabel column = same text). ass pinup: 63 groups, /pose page 1.8 s. Not phone-tested; web app headers unchanged.

## 2026-11-18 (later) - Simulator-tested: IPA 43de9d0 (CI run 44441123277)
- New `Tests/UITests/SpeedUITests.swift` (`[uitestspeed]` runs only these): mock gets a 30k album `big ass pinup`, `/_set`
  latency (thumbs 0.15 s/batch, pages 0.4 s), `/_thumbhits`, `/_lastxalbum`, `/pose?paths=1`. Tiles report
  `accessibilityValue` "thumb" once their image shows (GridVC ThumbCell).
- Results: 8 rounds of 5 fast flings on 30k: thumbs where it stopped in 0.08-0.11 s; relaunch with page 0 held 4 s:
  thumbs in 0.11 s, 0 refetched; Unlabeled pose + character search filters the album; long press Copy image +
  PC clip on one image (1 path sent).
- Bug the tests found: Unlabeled Pose ▾ sheet opened empty ("Nothing matches"); sheet moved to the tab root and loads
  `/xtags` + `/unlabeled` itself (`XPoseSearchSheet.load`).
- Old suite: 12 of 28 MixGalleryUITests fail, identical on the old IPA f7dd05f (baseline run 44437854999): stale
  tests, not regressions. Not fixed.

## 2026-11-18 - Instant thumbs + speed round (branch perf/instant-thumbs bb2a82b, CI run 44429947301; TEST server 18899)
Plain summary: thumbs where you stop show at once (phone-cached ones never wait for the server), a relaunch shows the
album's thumbs before the server answers, Unlabeled pose/character pickers are searchable, long press has Copy image.
- Cause measured: server thumbs were fine (30 at random spots 0.13 s, repeat 0.02 s). App: a thumb already on the phone
  waited for one of 4 network batch slots (`pump`), shared with look-ahead; flung-past tiles filled the slots.
- `ImageLoader` (API.swift): `thumb()` reads the phone copy on its own `diskQ` (skips tiles gone by then); only misses
  go to `high`. Visible tiles get 4 batches, look-ahead 2 more of its own (`lookBatches`). `setFlinging` (GridVC
  `trackFling`, > 2500 pt/s): no new server batches while flinging, lapses 0.3 s after the last frame.
- `PathSnapshots` (API.swift): each view's path list saved in Caches/pathlists (key = server + Source JSON, 40 kept).
  `GridModel.firstPage` shows it as blank rows with thumbs while page 0 loads (`previewing` blocks page fetches),
  keeps it if total + first path match, else drops it; `loadPaths` saves the fresh list.
- Unlabeled: Pose ▾ opens `XPoseSearchSheet` (search over pose tags, characters, classifier groups); Album options
  Character = `XCharSearchList`. Grid long press: `copyImage` (phone clipboard, original PNG) in Settings order list;
  PC clip on one image used `selected` after the long press restored the old selection ("Nothing selected"): uses `want`.
- Server speed fixes are on the TEST server only (gallery `gallery_server_speedtest.py` af6657b, port 18899): set the
  app's server to `:18899` to test them. App works on both. NOT checked on a phone (CI compile only).

## 2026-11-17 - #86 mix cards + #75 mix ids (branch fix/85-search-chips-labels f7dd05f, IPA f7dd05f, CI run 44163013766 attempt 2)
- Mix cards (`MixCards.swift` only): controls pinned at the top (no longer scroll away), always-visible search box
  (artist, mix text, note, style label), Style chip filters by one style label, columns 1-5 (`mixCardsCols`,
  3+ = only the "..." button, which then holds details/copy/fav), tapping a card title opens the mix sheet,
  style label lists = `## Style` of label_groups.txt (was a "contains style" guess). Sample lists use the server cover order.
- Server (gallery 32ea4cb, 8f34c44): `/mix_covers` puts bad / average(some impaint) folder samples last; 21 v3 samples
  removed from v4.5 cards (`drop_v3_from_v45_cards.py`, backup in gallery `backup\`). The /label 502s were fixed by the
  "labels path length" session (gallery 5c7dd1c, longer DOpus wait).
- #75 mix ids: extractor fixed (gallery f2dfc68); full id rebuild + meta card regroup runs tonight 01:30 (task
  `MixIdRebuildIssue75`, log `gallery_fable_build\backup\rebuild_mix_ids_issue75.log`), restarts 8899 at the end.
- First CI try was never picked up (no macOS runner); rerun of the push build passed. Old IPA `past versions\MixGallery 0.9 9f52e72.ipa`. Build repo private.

## 2026-11-16 - #85: search OR grouping, instant viewer chips, DOpus label sync (branch fix/85-search-chips-labels e1d64c8, IPA e1d64c8, CI run 43971707965)
Plain summary: 2 characters + a mix now searches both characters; viewer chips come from one fast batch call; labels set in DOpus show in the app within a few seconds, no refresh.
- Search (62442dd): OR used to join whatever chip sat before it, so "char A, mix, char B (OR)" was sent as A AND (mix OR B) = A + mix. `SearchTab.pullToKind` moves an OR term next to the last term of its own kind. Server was right all along (live: (A OR B) AND mix = 1797 = 1227 + 570).
- Chips (e1d64c8): cause measured: `/prompt` 1.5-3.8 s per image seen for the first time (PNG read + char gen detectchar), and the first image's label chips waited for it too. `ViewerVC.prefetchChips` asks `/chips_batch` for the images around the current one (6 back, 18 ahead), `meta(for:)` uses it until the slow lookup lands. Label chips render as soon as the catalog is loaded.
- Label sync (e1d64c8): new `LabelSync.swift` polls `/labelchanges` every 3 s; `GridModel.syncLabels` and `ViewerVC.applySync` take the server's list (Unlabeled albums: only real pose labels replace the WD guess). Images are not dropped from Unlabeled / Hide after labeling views by a DOpus label.
- Server (gallery adc6183, LIVE 8899): `/chips_batch` 25 images 4-20 ms (first call after a restart ~0.9 s), characters equal to `/prompt` on 21 of 25 (other 4 only lack the series suffix until `/prompt` answers); `/labelchanges` journal tested on a throwaway log (add, remove, non-ASCII, partial line); label log read every 1 s (was 5 s).
- Later the same day (app f4a8e29, IPA f4a8e29, CI run 43974102424; gallery a08dacd, LIVE 8899): "must be instant, indexed". Label sync is a long-poll now (`/labelchanges?wait=25` held open, answered the moment the label log grows; server tick 0.25 s; woke a waiter 183 ms after the log write on a throwaway log). Chips: answers of the slow `/prompt` lookup are kept in `gallery_fable_build\chip_index.sqlite` (table `chips_v1`, bump the name when character rules change), so each image pays it once ever; the viewer asks for 20 back / 180 ahead in one call (200 images 12 ms median, worst 40 ms over 200 calls; server handles 175 -> 175, working set 1941 -> 1940 MB). Previous IPA `past versions\MixGallery 0.9 e1d64c8.ipa`.
- Evening, NOT IN AN IPA YET (app commit after f4a8e29): Search facet row lists every top-level group of label_groups.txt (Body, Scene, Count, Inpaint, Style, Workflow were missing), `SearchTab.facetRow`. Owner was angry about two IPAs in one round without all of #85: build ONE IPA only when everything asked is in (ask whether #86 goes in first).
- IPA 9f52e72 (CI run 43980341531, compiled first try) has everything below; previous `past versions\MixGallery 0.9 f4a8e29.ipa`. Search label facet sheets open in file order ("Your order" / Most used / A-Z). #86 (mix cards, style labels, 502) is being done by ANOTHER session, not here.
- Asked the same evening (in IPA 9f52e72): (1) Search facet chips and sheet lists follow label_groups.txt order (`facetGroups`, `groupList`; the sheet's own count / A-Z sort still overrides inside a sheet). (2) Label sheet: drag a chip onto another to reorder inside a tab or subgroup (`LabelOrder`, UserDefaults `labelSheetOrder`, phone only, label_groups.txt untouched; `.draggable` + `.dropDestination`, long press still opens the badge menu). (3) Viewer label buttons moved from above the stars to the bottom, right under the quick tags (2 lines, shrink to 9 pt), long names shortened by `ViewerVC.shortLabels` ("average overweight or bad body shape(i2i only)" -> "avg ovrwght", "impaint needed watermark or text" -> "inp wmark text"; same-looking names get more words; rule replayed in Python on all 399 labels, no clashes). None of this is compiled.
- Empty search thumbs (gallery 316a708, LIVE 8899): files exist, `_allowed` refused paths of mix images outside a pose dir; `_nonpose_allowed` (mix_nonpose.json) now allows them. 107 sampled: 25 -> 104 served, the other 3 files are gone.
- Chip index backfill: `gallery_fable_build\chip_index_backfill.py` (asks the live server /prompt for the 79,315 images with no character album, newest first, ~1.1 s each = about 21,000 a night). One-time task `ChipIndexBackfillTonight` 2026-11-17 01:00-07:00, BelowNormal. Log `chip_index_backfill.log`. It calls char gen's detectchar about once a second.
- NOT verified: a real DOpus label arriving in the app (no label was made between the restart and the check), anything on a phone.
- IPA `ios apps\MixGallery\MixGallery.ipa` = e1d64c8; old one `past versions\MixGallery 0.9 8c82b6d.ipa`. Build repo private again.
- Still open in #85: empty thumbs in search for images not in a pose dir, style / body label filters in Search. #86 untouched.

## 2026-11-14 - Issue #84 round (branch fix/84-filters-labels 8c82b6d, IPA 8c82b6d, CI run 43664048104)
Plain summary: filters, label sheet, badges, WD captions, Set as template and grid/viewer bug fixes from #84, all on one branch, one commit per feature.
- Filters: button only (no bottom swipe-up); label tabs split "In this view" (by count) / "Not in this view"; chip hold > "Hide in this view only".
- Label sheet: "Already on" row; Swap opens on Recent; a combo in Swap marks the other pose labels for removal. Labels pill hold menu: pinned combos.
- Grid long press: up to 8 entries, Settings > Grid > Long press labels first (toggle on that image).
- Settings > Label badges: any label, 1-3 letters + color (Prefs.labelBadgeColors); grid badge uses the first badged label's color.
- WD tagger names: server /xalbum rows carry wd=1; tile caption yellow at the top (Row.wd).
- Set as template: viewer ... > Generate > Set as template (5 presets) -> /chargen savetemplate_from_image (gallery allowlist).
- Fixes: path list dropped on sort change (wrong thumbs); no jump-to-top when the first image is removed, anchor kept when images leave; viewer labels update grid captions + hide-after-label; "Loading more..." instead of false Last image; poselabel sort/headers only Pose/Framing/Secondary (WD rows keep their names); batchLabel uses the selection at tap time (long-press label sent nothing - found by the UI test).
- Verified: 8 XCUITests (Tests/UITests/Issue84UITests.swift, mock server with fake images, "[uitest84]" in a commit runs only these) all pass with screenshots; live 8899 wd flag + poselabel sort checked. NOT checked on a phone.
- Not done: refresh crash (no repro), stale labels purge, auto-hiding up/down scroll buttons, template picker in the Generate sheet. Old IPA `past versions\MixGallery 0.9 a6a03e2.ipa`. Build repo private.

## 2026-11-11 - Batch PC clip / label send every selected image (abf1ada, no IPA yet)
Plain summary: a selection running onto grid pages not loaded yet sent only the loaded rows (39 of 60).
`GridModel.fill(_:)` loads those pages first; batchLabel and batchPcClip await it. Not compiled; sent to the thumb session for its IPA.
Open: batchImmich and batchGen still use selectedRows without fill. Server: `/facets` UnboundLocalError (local `_xa_labels` at gallery_server.py:7305).

## 2026-11-11 - grid thumbs from a whole-album path list (branch feat/grid-thumb-paths a6a03e2, IPA a6a03e2)
Plain summary: a tile no longer waits for its 200-row page before it can ask for its thumbnail. The app reads the
album's whole path list once (`paths=1`), so wherever you stop, the tiles on screen ask for thumbs at once.
NEEDS THE TEST SERVER: Settings > server `http://192.168.1.4:18899` (gallery `gallery_server_thumbtest.py`, 993d6fa).
On live 8899 `paths=1` is ignored and the app behaves as before.
- Measured first (live 8899, phone is on LAN 192.168.1.3): 30 thumbs 6-26 ms, but a `/pose` page is 350-650 ms and
  had to land before any thumb of that spot was asked for. Immich has the asset list in a local DB (zero requests).
- Immich code read: `mobile/ios/Runner/Images/RemoteImagesImpl.swift` (one cancellable GET per tile, URLCache),
  `thumbnail.widget.dart` (thumbhash first, 100 ms fade), `timeline/fixed/segment.model.dart` (placeholders while flinging).
- App: `Source.swift` `listRequest` (shared route + query of album / label / unlabeled / posetag / xalbum),
  `fetchPaths`; `GridModel.thumbPaths` / `thumbPath(i)` / `loadPaths` (dropped and re-asked when a page disagrees,
  kept in step by `remove`); `GridVC.fillBlank`, `pathsChanged`, look-ahead uses the list; `ThumbCell.blank(keep:)`.
  `ImageLoader`: look-ahead alone uses at most 2 of the 4 batch slots; disk-cached thumbs of a batch decode side by side.
- Replay on the test server (51 stops: top, bottom, every part, 25 random, bottom-to-top drag, 24 tiles each):
  ass pinup (32,829): thumbs 624 ms -> 33 ms median (worst 63 ms); newest first 663 -> 35 ms. V5 ass pinup and
  Unlabeled api best riz were already ~30 ms (their pages are 11-30 ms), no change there.
- Search views added same day (a6a03e2, IPA a6a03e2, CI run 43070534928; gallery ec3f84b `search_index.search(paths_only=)`):
  `searchItems` shared by page fetch and `fetchPaths`. All albums 190,184 paths = 1.9 s once, 2.7 MB on the wire
  (about 30 MB in memory on the phone, not measured there); landing 514-660 ms -> 33-49 ms. Order + total equal to
  the pages on all checked views (flat sort, grouped, label filter, V5). Id search without a sort keeps album
  headers and in-order paging (not sparse), so it has no path list. Old IPA `past versions\MixGallery 0.9 8cb017c.ipa`.
- First-ever thumbs of brand-new images are still built on request (V5 newest, first screen: 1.1 s once).
- A tile showing only its
  thumbnail cannot be tapped until its row lands. NOT checked on a phone (compiled in CI only).
- Not built: thumbhash blur placeholder (needs a one-time pass over every thumb, ask first), path list kept on the phone.
- Includes abf1ada. Old IPA `past versions\MixGallery 0.9 c3a2277.ipa`. Build repo private. Not merged to webapp-port.

## 2026-11-11 - Label sheet Swap pose (c3a2277, IPA c3a2277, CI run 42995985044)
Plain summary: Labels sheet has Add / Swap pose; Swap lists the images' Pose / Framing / Secondary pose labels
(on any selected image, with counts), all start kept, tap marks one for removal; pick new pose, tap Swap.
- TabbedLabelSheet(current:, have:) + swapMode/swapRemove; callers pass per-image counts (SourceView labelCounts /
  sheetHave from /imglabels_batch, ViewerVC meta labels). NOT checked on a phone (compiled in CI).
- IPA has everything from this session (#82, Hide posed, PC clip hashes, Swap). Old `past versions\MixGallery 0.9 96b2c6a.ipa`.
  Build repo private.

## 2026-11-11 - PC clip sends hashes (96b2c6a, IPA 96b2c6a, CI run 42993498714)
Plain summary: PC clip of many files no longer times out; the server finds NAI gens files from the hash DB.
- App sends hashes[] with paths (timeout 120 s). Server gallery 76d2d13: one SQLite query, no exiftool, no stat.
- Verified: 60 real rows -> 60 NAI gens files in 0.035 s (lookup only; the clipboard write itself not run). NOT on a phone.
- Label "failures" of 66 files (03:52): DOpus applied all 66 (result OK verified=66) 4 s after the server's 11 s
  wait; server now waits 30 s min (gallery 4e729dd). Old IPA `past versions\MixGallery 0.9 96e7289.ipa`.

## 2026-11-11 - Filters "Hide posed" pill (96e7289, IPA 96e7289, CI run 42989724654)
Plain summary: Filters has a Hide posed pill that leaves out images with any Pose / Framing / Secondary pose label.
- App: FilterState.hidePosed (optional, old bookmarks decode) -> hideposed=1; chip "no pose labels". Server gallery c11c93f.
- Verified on live 8899: boy and girl ass 7877 -> 21, 0 pose-labeled rows leak. NOT checked on a phone.
  Old IPA in `past versions\MixGallery 0.9 d2c1726.ipa`. Build repo private.
- Label write failures (gallery_errors.log): 36/38 = paths >= 260 chars skipped by DOpus; 03:41 one = DOpus 8 s timeout. Not fixed.

## 2026-11-11 - #82 repeated rows fixed (d2c1726, IPA d2c1726, CI run 42987483040)
Plain summary: labeling with Hide after labeling in a normal album no longer makes rows repeat further down.
- Cause: GridModel.remove shifted loaded rows up, but the server still lists those images, so later pages landed
  at the old offsets and repeated a block (size = images hidden). Server /pose and /thumbs verified dup-free.
- Fix: remove(serverKeeps:) keeps hidden server positions (`skip`), maps server index <-> local slot in need /
  pageBlank / loadPage. Unlabeled/untagged/unrated views keep the old behavior (server drops them too).
- Verified: Python replay of the grid logic on live 8899 pages (boy and girl ass): old 5 dups, new 0, slots in order.
  NOT checked on a phone. Old IPA in `past versions\MixGallery 0.9 67993de.ipa`. Build repo private.
- Pending: pose label Swap option (mockup sent, waiting for go).

## 2026-11-10 - labels button hold menu, Refresh, label headers (IPA 67993de, CI run 42947482256)
- Selection labels button: tap = label sheet, hold = last 10 labels + More label actions. View menu: Refresh (grid + label groups). Sort Tags (pose/meta label): section header per first label (non-sparse grid, `gridFetch` sets row.album). Server (gallery): labels of renamed album hardlinks `<nn>_<pose>_<NAI name>` found under the NAI gens name (`_labels_of`, `_row_labels`). NOT checked on a phone.

## 2026-11-10 - recent combo -> combo group (IPA 39eed05, CI run 42943710052)
- Label sheet Recent rows: hold > Save to combo group (Ungrouped, a group, or New group...). Old IPA in past versions (8cd45fd). NOT checked on a phone.

## 2026-11-10 - recent combos capped + labels button menu (IPA 8cd45fd, CI run 42941826772)
- Label sheet Recent tab: 5 recent combos, rest behind More. Selection bar labels button: tap = menu of the last 10 labels (check = on all selected; tap toggles), More..., then the old label actions. Old IPA in past versions (3ba232c). NOT checked on a phone.

## 2026-11-10 - Unlabeled label sheets check real labels (IPA 3ba232c, CI run 42935115093)
- Grid label/pose sheets in Unlabeled albums took check marks from row labels (WD pose guesses). Now `openSheet` fetches real labels via new server POST /imglabels_batch (gallery, live 8899). Old IPA: `past versions\MixGallery 0.9 a82472a.ipa`. NOT checked on a phone.

## 2026-11-10 - #81 + label refusals, combos, label search (webapp-port a82472a, IPA a82472a, CI run 42929937333)
Plain summary: one skipped image no longer makes a whole label batch "refused"; pose sheet shows only Pose /
Secondary pose / Framing (+ what the selection has, tap to remove, refresh); grid captions are only those
groups, wrap to 3 rows and update right after labeling; style labels can get a grid badge (hold the label in
the label sheet); Filters: picked chips scroll in their own box, label tabs list every label, "Hide labeled"
pill; saved label combos in groups (label sheet Combos row, More, Save as combo; stored on the PC
`gallery_fable_build\label_combos.json`); every label search takes partial words and * wildcards; hold the
select button = restore last selection; selection bar leaves room at the bottom of the grid.
- Cause of "28 refused": DOpus label script (`apply_gallery_label_from_queue.js`) skips paths over 259 chars
  (JScript FileExists), server replied ok:false, `API.postJSON` threw, the app counted the whole chunk refused.
  Now `postJSONLoose` + per-image `reasons` from the server; toast says "N skipped (path too long)".
  Long album paths are still skipped by DOpus (not fixed: shorten the folder/file name).
- Server gallery ab12dc6 (live 8899): /label_batch `reasons`, GET/POST /label_combos.
- NOT checked on a phone. Old IPA in `past versions\MixGallery 0.9 be4da86.ipa`. Build repo private.

## 2026-11-10 - #80 labels/chips (branch fix/80-labels-chips, 2ae01ca, NOT COMPILED)
- Label combos: one apply action = one history entry (was: anything within 2 min merged). Recent dropdown keeps 10.
- Unlabeled albums (xalbum): viewer shows every real label incl. meta (todd, V5...) from /imglabels, not the row's WD pose tags.
- Web app (gallery_fable_build a93ae6b): "+ Label > More" tabs follow label_groups.txt.
- Still open: v5/v3 unlabeled albums have no fuzzy prompt id at all (fz blank server-side), rating in single viewer applies to current only, quicktag/rating retry queue.

## 2026-11-10 - sort fix + Labels Clear (webapp-port 13c5f2e, IPA 13c5f2e, CI run 42840045725)
Plain summary: sorts no longer apply the previous sort (newest gave oldest, late sort); Labels sheet has Clear.
- 854ca1e SourceView sort onChange built the request from the pre-change `source` (old sort): now uses newSort.
- fff2a2e TabbedLabelSheet Clear (top left): drops this sheet's picks only (staged = current).
- d048252 merged into webapp-port as 13c5f2e, so this IPA also carries the grid work (d2c24a9, f52d82f).
  IPA `ios apps\MixGallery\MixGallery.ipa`; previous `past versions\MixGallery 0.9 fff2a2e.ipa`.
  Build repo set private again; NEXT item 7 below is done.
- Server: nothing left to deploy. Live b92b18c already reuses the /xalbum filtered list, so on 8899 a sort
  switch is 0.05-0.34 s and a page 0.02-0.04 s (was 0.6-1.9 s per request). My extra cache branch
  (gallery `fix/xalbum-sort-cache`, cd87913) is redundant, left unmerged.

## 2026-11-10 (random access) - rows load by position like Immich, IPA af4f39b (CI run 42875213261)
Plain summary: the grid no longer loads pages 1, 2, 3... in order. Every image of the album has a slot from page 0 on,
and only the pages around the screen are fetched (nearest first, 3 at once), so any spot of the 31k album costs one page.
- Measured first (live 8899): thumbs were NOT the delay (30 cached thumbs 0.02 s warm); pages were 0.2-1.1 s each and
  loaded strictly in order, so the end of `api char gens best riz` waited behind ~158 pages (30-80 s).
- Immich model (`mobile/lib/domain/services/timeline.service.dart`: `loadAssets(index, count)`, `hasRange`, placeholder
  row until the window is loaded). Ours: `GridModel.sparse`, `rows` = one slot per image, unfetched slot = blank row
  (`Row.isBlank`, empty path). `GridVC` reports the rows on screen (`onNeed`) -> `GridModel.need` -> `pump` / `loadPage`
  (one page before, two after). A page that lands only refreshes the tiles on screen (no reloadData).
- Off (old in-order paging) when the first page is not a full 200 rows, and for views with album headers (id search
  without a sort): `GridModel(sparse:)`.
- Viewer gets the unbroken run of loaded rows around the opened image (`runStart`, `run(from:through:)`, `Opened.base`);
  all indexes crossing grid <-> viewer are shifted by `base`. Swiping forward loads the next page; swiping BACK stops at
  the start of that run (usually 200+ images before where you opened). ViewerVC itself not changed.
- Scroll restore: anchor saved as "index<TAB>path" (`SessionState.saveAnchor(_:index:for:)`, `anchorIndex`), so a big
  album jumps back to the row number before that page is loaded. Old saves (path only) restore within page 0 only.
- Select all = loaded rows only (`loadedIndexes`). Count pill shows the total, not "loaded / total".
- Server gallery fcbe953 (live 8899): /thumbs reads a batch 8 at a time; /xalbum list kept 120 s. 25 random landings:
  page median 0.02 s (max 3.0 s on a list rebuild), first 30 thumbs median 0.18 s (max 1.3 s).
- NOT checked on a phone. Not built: rows kept on the phone (Immich has them in a local DB, zero network per landing),
  blurry colour placeholder (thumbhash). Owner is weighing a fork of the Immich app instead; asked to try this IPA first.
- IPA `ios apps\MixGallery\MixGallery.ipa` = be4da86 (CI run 42878607575) = af4f39b + fix/80-labels-chips merged (one conflict:
  the ViewerRepresentable line, now `rows: vrows` + `allLabels:`). Previous `past versions\MixGallery 0.9 af4f39b.ipa`,
  before the grid change `past versions\MixGallery 0.9 13c5f2e.ipa`. Build repo private.

## NEXT: finish the Immich-style grid (item 1 DONE in af4f39b, items 2-6 still open)
Owner wants grid thumbs instant and smooth on big albums (unlabeled api best riz ~25k, V5 ass pinup), like Immich.
Half done in d2c24a9 + gallery 7ef66f5/b92b18c (entry below). Left to do, in this order:
1. Random-access pages (the real Immich model, `mobile/lib/domain/services/timeline.service.dart`: total known up
   front, assets loaded by (index, count) window around the screen). Now `GridModel` only appends page N+1, so a drag
   to the end of a 25k album loads ~125 pages first. Needs sparse rows (page -> rows) in `GridModel`, and every
   `rows[i]` user checked: GridVC, ViewerVC, selection indexes, `remove(paths:)`, restore/reveal. Server pages are
   already random access (`page=`), 0.02-0.04 s each.
2. Time and fix the routes not checked: `/pose` (4.5 albums), `/labelfilter`, `/search`, `/posetag_imgs`,
   `/unlabeled` (curl -w %{time_total}, cold and warm). Look for per-row `os.path.isfile` / `os.stat`.
3. First-ever thumb of an image still costs a stat (0.4-1.2 s per 30): warm `_SRC` for a whole album in the
   background when its first page is asked (now only the next 4 pages), or a one-time night sweep (ask first, hours).
4. First page of an album after a server restart is 2-8 s (lazy index load): add to the startup prewarm.
5. Find why one os.stat in `Downloads\NAI gens` costs ~0.12 s (bimodal: some files 0 ms, some 150-200 ms, repeatable).
6. Phone check of d2c24a9 (blank tiles filling in, scroll bar, retry). Not run on a phone yet.
7. Build repo `ShadowXebec12/mixgallery-ios-build` was left PUBLIC (another session was building): set it private.

## 2026-11-10 (grid) - whole album laid out at once, rows kept ahead, IPA d2c24a9 (CI run 42836487967)
Plain summary: the grid stall was mostly the server (gallery 7ef66f5, b92b18c: pages 21-27 s -> 0.04 s, see
FABLE_HANDOFF). App side, after reading Immich's timeline code (total known up front, assets loaded by window):
- d2c24a9 `GridModel.gridTotal` -> `GridVC.total`: the grid shows every tile of the album from page 0 (blank until its
  row arrives, `ThumbCell.blank()`), so the scroll bar spans the album. Not with album headers (id search).
- Rows are kept 1000 (5 pages) past the last tile on screen (`keepAhead`); each page that lands asks for the next.
- A failed page is retried 3 times (1.5 s apart) before the list ends; one timeout used to end the album.
- Pages still load in order (no random access): dragging to the end of a 25k album loads ~125 pages first.
- IPA `ios apps\MixGallery\MixGallery.ipa` = d2c24a9; previous `past versions\MixGallery 0.9 2647d35.ipa`.
  Build repo left PUBLIC: another session's build (fix/sort-stale) was running on it.

## 2026-11-10 (later) - #79 regressions fixed, IPA f84c97f (CI run 42753409861)
Plain summary: edge tap works again and the rest of #79 is done.
- 46ed1d4 edge tap: the fd48019 crash guard checked `isTracking`, which is still true when a tap fires, so EVERY
  edge tap was dropped; also willTransitionTo no longer sets pagerBusy (could stick). Guard = dragging/decelerating.
- 164e8e8 Filters sheet label tabs = label_groups.txt tabs in file order (subgroups inside), plus "Ungrouped";
  Style tab only when label_groups has none. No counts for the view (Search with nothing) = whole groups shown.
- 3204410 drawer All filters on every view: when the open view takes no filters, picks open All albums.
- f84c97f `LabelSearchBar` replaces .searchable in the label sheets (Tabbed, Add/Remove label, Pose label, viewer
  Labels): no Cancel. Select mode ends when a selection is cleared (no "0 selected" bar).
- IPA `ios apps\MixGallery\MixGallery.ipa` = f84c97f; previous `past versions\MixGallery 0.9 5b85529.ipa`.
- 2647d35 (IPA, CI run 42754404030): drawer All filters label groups = label_groups.txt tabs + Ungrouped (where the old
  Pose/Meta/... ids sat in Settings > Order). Previous IPA in `past versions` as f84c97f.

## 2026-11-10 - Unlabeled Filters, grouped label sheet, multi-select labels, id search headers (IPA 5b85529, CI run 42752527257)
Plain summary: one IPA with this session's fixes plus the Search checkbox branch (merged, compiles).
- a1e81fe Unlabeled album: Filters button opens FilterSheet (UnlabeledTab `xfilter`, `applyFilters`); xalbum fetch
  sends every filter key; `fetchFacets` case .xalbum (server /facets source=xalbum). Album options stay on "Album ▾".
- 7ba93ab selection label button / Add label... / grid long-press Add label = `TabbedLabelSheet` (label_groups tabs);
  ticks = labels on every selected image; `batchLabel([String], op)`, undo per label. Remove label... is still flat.
- 58deea6 viewer: label sheet and "+ Label" recents work on every selected image when there is a selection.
- prompt id chip: hold = This view / Everywhere / Copy; Settings toggle "Prompt id chip opens every album".
- 5b85529 `Source.isIdSearch` (global + pid / mix / char): album headers, and a sort no longer sends flat=1 there
  (server sorts inside each album).
- Merged search-multiselect (43f4202, 5338534) fast-forward.
- Server gallery a6fdbb6 (live 8899): sorts missing last + case-insensitive character, V5 chars, char chips without char gen.
- IPA `ios apps\MixGallery\MixGallery.ipa` = 5b85529; previous `past versions\MixGallery 0.9 38708db.ipa`. Build repo private again.
- Still open from #79: edge tap (Settings toggle on, not reproduced, not changed), Filters sheet tabs vs label_groups.txt,
  drawer All filters greyed outside albums, "0 selected" pill, Cancel in label search, character fallback misses
  some single-name V5 prompts.

## 2026-11-09 (late night) - Search facet checkboxes + OR group brackets, 43f4202 (branch search-multiselect, NOT COMPILED)
Plain summary: every Search facet opens a checkbox sheet, so several characters and several poses can be ticked at once.
- 43f4202 `SearchTab.swift` only. `FacetPickerSheet` is multi-select (tick rows, Done applies). Char, Series, Mix use it,
  and Pose / Secondary / Framing / Male / Model / Request now open the same sheet instead of a tap-once menu.
- Ticks in one facet become ONE OR group appended at the end (`setFacet`); facets AND together, so
  (mikasa OR nobara OR makima) AND (frontal OR ass). Reopening a facet shows its terms ticked; unticking removes them.
  NOT terms are never touched by a sheet.
- Term bar draws green ( ) around an OR group; `SearchTerm.text` writes the same brackets. Removing the first chip of
  a group makes the next one lead it (`removeTerm`), so the rest does not fall into the group before.
- No server change, same code for 4.5 / V3 / V5. Version and Favorites chips unchanged.
- Not compiled, not in an IPA: the "Mix gallery issues" session merges this branch and does the one build.

## 2026-11-09 (late night) - app icon, 38708db (IPA 38708db, CI run 42716450228)
Plain summary: the noir film strip icon is in a built IPA now. 38708db adds Sources/Assets.xcassets/AppIcon.appiconset (AppIcon-1024.png) and points project.yml at it; CI run 42716450228 succeeded 22:59.
- Checked the artifact itself: Payload/MixGallery.app has AppIcon60x60@2x.png, AppIcon76x76@2x~ipad.png and Assets.car (104 KB). The previous IPA (3221820) had no Assets.car and no AppIcon files at all, so the blank icon on the phone was the build, not the phone.
- IPA `ios apps\MixGallery\MixGallery.ipa` = 38708db (2,587,672 bytes). Previous copy in `past versions\MixGallery 0.9 3221820.ipa`.
- Not installed on the phone yet; sideload the new IPA to see the icon.

## 2026-11-09 (late night) - leftovers from the #78 list, 522d540..3221820 (IPA 3221820, CI run 42714489833)
IPA `ios apps\MixGallery\MixGallery.ipa` = 3221820 (also holds the review fixes ff37eda..80bccad); previous in `past versions\MixGallery 0.9 06e811b.ipa`.
Plain summary: Discard button, faster viewer chips, "N hidden" in Search and the UI test file are done; server parts live on 8899.
- 522d540 + 1fffa46 stuck banner: red Discard next to the pill (`LabelRetry.discardStuck`, only the stuck ones, logged).
- f5e4fcb viewer chips: /imglabels, /quicktag_membership and /prompt run side by side (`async let`); the quick tag call
  sends the row hash `h`. Server `_nai_gens_path_h` skips exiftool: 540-1450 ms -> ~20 ms, same answers on 30 images.
  NOT put in the row payload as planned: measured, row `chars` is empty for most images (/prompt found a character on
  25 of 30, the row on 5) and /prompt costs ~70 ms per image, so 200 rows a page would add ~14 s.
- 1fffa46 Search: grid count shows "· N hidden" (`HiddenCounts`, a second request `/search?...&hidden=1&per=1` after
  page 0, so the page itself is not slowed). Checked live: a label that is hidden gives hidden 277 = its /labels count.
- 3221820 UI tests: two missing `}` (test26, test27). Brace count is balanced; the tests were NOT run and are still stale.
- Server findings, nothing changed: RAM is ~1.95 GB a few minutes after every start (baseline, not growth). Drawer is
  only slow until the startup prewarm finishes (server answers after 114-330 s, /pose_base 85 ms warm). Faster start =
  saving the built indexes to disk, not done.
- Still open: path heal by hash + nightly sweep (owner: later), V3 quick tag lookup still uses exiftool, #64.

## 2026-11-09 (night) - code review fixes, ff37eda..80bccad (COMPILES, CI run 42710816328, NO IPA yet)
Plain summary: a read-through of grid, viewer, image loader, label queue and laptop backup found 10 issues; 9 are fixed.
- ff37eda LaptopSync: nothing is pushed until the laptop copy was read once (`pulledOK`; a fresh install that could not
  reach the server used to overwrite the backup with empty settings); snapshot built once after writes stop, not per
  UserDefaults write; restore also reloads AlbumHistory, SavedSearchStore, LabelUndo, LabelRetry (new `reload()`).
- 483d8d7 ImageLoader: /img decoded at max 3072 px into its own cache (`big`, 160 MB / 8 images), thumbs keep `mem`;
  `fetchSingles` holds its batch slot until all singles are back.
- 165930f `API.v5Scope` (task-local) set by `fetchPage`; fetches no longer write `API.v5`, GridScreen sets it on appear
  and when the viewer opens.
- 9cea758 `GridModel.rowsVersion` -> `GridVC.apply(_:version:)` returns early when rows did not change.
- 80bccad batch label text says queued vs refused (refused are not retried, by design of #74 item 2); `batch()` throttles
  the progress toast and batch rate posts one `imagesRated` for the whole run.
- NOT fixed: stale image/thumb cache by path (server sends `immutable` with no version; needs a version in the URL,
  e.g. file mtime, server + app). Batch rate/fav/quick tag are still one request per image (needs batch routes).
- Not reviewed: Search, Jobs, Wiki, Filters, Gen, Unlabeled, Mix cards screens.

## PROGRESS 2026-11-09 (build started, usage limit hit)
- DONE, NOT COMPILED: fd48019 viewer (crash guard, filmstrip stars/colors/paging, orange clear X, prompt info button,
  share/copy real file, Copy image gesture, Queue for later in viewer + grid menu, Generate "Use queued images",
  clear selection after labeling); 94abd8a backup all settings. Pushed to webapp-port.
- DONE + LIVE on 8899: gallery 60e8053 (unicode /img header, quick tag api char gen path, DOpus result read retry,
  unknown labels rejected 400 -> app already drops 400s from the retry queue, label failures logged). Tested on 18995.
- Owner REJECTED filename-based healing of moved files (removed): moved images wait for hash-based tracking.
- NEXT: compile-only CI of fd48019 + 94abd8a (temp public build repo), then items 2-9 below (chips, range select,
  jump buttons, sidebar long press, label sheet Recent/subgroups, label_groups.txt everywhere, exclusion presets,
  search facets/history). Stuck-banner Discard button not done.

## 2026-11-09 (evening) - #78 round built, IPA 06e811b (CI run 42682133605, NOT PHONE-TESTED)
Plain summary: the whole #78 build list is in one IPA. Previous IPA in `past versions\MixGallery 0.9 e672152.ipa`.
- 8369926 drawer layout B (Pose labels from label_groups, chevron opens framing/secondary sub-rows, sub-row = pose AND
  label) + Unlabeled album drawer (sidebar button / left-edge swipe, filters the album in place, Match any = label_mode=or).
- 774c9fa viewer chips ordered/colored by label_groups (Pose, Secondary, Framing, Request type, Cross model, Model), 3 rows then +N.
- ae4511c/b562bff drag range select; f661d5c jump top/end buttons, hold sidebar button = recent views + More history.
- 176316d/736c05c label sheet Recent tab (pins, combos within 2 min, singles, time ago), tabs + collapsible subgroups from
  label_groups.txt (ONE LabelGroups class, loadFile()); recents POSTed to /label_recent which MERGES into DOpus's
  %TEMP%\dopus_live_label_recent/_combos/_pins.txt (DOpus button not changed to read app pins).
- 7c8983d exclusion presets can hold a whole group (`group:<name>`, server expands from label_groups.txt).
- 06e811b Search facets wrap (Pose/Secondary/Framing/Male/Model/Request from label_groups), full Char/Series/Mix sheets, unlimited history with date + count.
- Server (gallery 8f90641, label_groups route, 213cd13, 72ac1f4; live 8899): /pose_base(_imgs), /label_groups, /label_recent, group presets.
  /pose_base cold after restart ~150 s (index build), warm 0.003-0.06 s. Server RAM ~2.0 GB (was 1.3-1.5), not attributed.
- NOT done: chips data in the row payload (still per-image lookups), exclusion count note in Search, stuck-banner Discard,
  server path heal by hash + nightly sweep; chip screens keep left-edge swipe = Back. UITests file broken (line 746).

## DECIDED 2026-11-09 (later)
- fd48019 + 94abd8a COMPILE in CI (run 42673837984; uitest job fails on stale UITests file line 746).
- Pose drawer = layout B: chevron per pose, expand shows framing (teal) / secondary (purple) sub-rows with counts.
- Top bar in EVERY grid view (pose drawer views, Unlabeled, chips, Search, mix cards): sidebar, sort, title,
  filter circle, select, Filters sliders. NO figure/pose icon: drawer opens only from the sidebar or a
  HashPhotos-style edge swipe. Picking a pose never replaces/hides Filters; in Unlabeled it filters that album in place.

## NEXT SESSION: START HERE (updated 2026-11-09, design session)
Owner approved every item below through mockups but has NOT given the "go" to build. Wait for the go.
WARNING: uncommitted half-done edits in the working tree (branch webapp-port). ViewerVC.swift does NOT compile yet:
`appendRows`, `onNearEnd` storage, FilmCell `configure(... starCount:color:)` are referenced/half-added. Also edited:
Prefs.swift (`clearSelAfterLabel`), SettingsView.swift (toggle), LaptopSync.swift (key), SourceView.swift
(batch clearAfter, onNearEnd passed to viewer). Finish or review these first (`git diff`).

Label grouping is now canonical: `prompt db\gallery_fable_build\label_groups.txt` (memory `reference_label_groups.md`,
editor artifact https://claude.ai/artifact/PNgvjH23k9ubAbNYeKBEZx). `## Tab`, `## Parent / Sub` = collapsible subgroup,
order inside a group matters. Every label UI must read it (no heuristics).

Diagnosed (with evidence):
- CRASH (MixGallery-2026-11-09-102452.ips): SIGABRT in UIPageViewController, `ViewerVC.edgeTapped -> goTo ->
  setViewControllers` while a swipe was settling. Fix: busy flag (willTransitionTo / didFinishAnimating, completion of
  animated set) + skip when pager scroll isDragging/isDecelerating.
- App/server error log is `gallery_fable_build\gallery_errors.log` (client_log + server errors). Check it FIRST.
- 52x /img crash today: UnicodeEncodeError latin-1 in Content-Disposition for names with ’ or U+FFFC -> RFC 5987
  `filename*=UTF-8''...` (also /thumb).
- 106x /thumb 404: stale paths after images moved (`00000 v4.5 and v4\frontal pinup`, paths cut in log).
- Quick tag "no path" (#78): `_nai_gens_path` returns "" for api char gen images (Pictures\...\Non indexed\nai api
  character gens); quicktag_append/remove must fall back to the original path.
- Stuck labels: /label 502 = shared temp file `dopus_gallery_label_result.tsv` collision (use per-request temp);
  label_batch "failed" with no reason (log path + DOpus report); bare "overweight" is not a DOpus label -> server
  rejects unknown labels, app never queues them, stuck banner gets Discard.

Build list (app, one commit per feature, compile-only CI every 4-5, ONE IPA at end):
1. Viewer: crash guard; filmstrip star badge + grid border color bar + keeps paging (onNearEnd -> model.loadMore,
   updateUIViewController appends rows); orange X (xmark on orange circle, no text) next to select button, only when
   selection non-empty; prompt info button bottom-right next to quick tags; share sends the file with its real name.
2. Chips: data comes with the row (server adds characters + quick tags to row payload, no per-image lookups); show Pose,
   Secondary pose (+subs), Framing, Model, Request type, color per group, max 3 rows then "+N". Open Q: Cross model gen
   chips?
3. Selection: Photos-style drag range select (sideways drag selects, vertical scrolls, drag back unselects, start on
   selected = deselect, edge auto-scroll + loads pages, haptics) in every grid; "Clear selection after labeling"
   toggle (default on, batch label + quick tag).
4. Grid: HashPhotos jump top/end buttons while scrolling (fade after ~1.5 s); scroll restore after viewer in Search +
   mix cards (albums/Unlabeled already); long-press SIDEBAR button (top-left) = recent views + More history.
5. Gestures: "Copy image to clipboard" action. "Queue for later" in viewer menu under Add to pose list + grid long-press
   menu (reuse JobQueue); Generate sheet switch "Use queued images (N)".
6. Label sheet: Recent tab first (pins, then recent combos (applied within 2 min = one combo), then singles, newest
   first, time ago; tap row stages all; long-press pin), share files with DOpus button (Temp\dopus_live_label_recent/
   combos/pins.txt) via server; all tabs wrap to 2 rows; subgroups collapsible, auto-open if a label in it is on.
7. Filter sheet + pose drawer + chips from label_groups.txt. Open Q: pose drawer "combined with framing + secondary"
   = show those labels per pose row, or extra rows?
8. Always-excluded -> named exclusion presets (categories/subgroups + single labels), rules sent with grid query,
   resolved server-side from in-memory label index + label_groups.txt (new labels covered instantly).
9. Search: facet dropdowns in 2 wrapped rows (4.5, Char, Series, Pose, Secondary, Framing, Male, Model, Request, Mix, ♡);
   pinned searches move into Saved; Char/Series/Mix open full searchable sheet (Most used / A-Z, not top 40);
   search history: unlimited, date + use count, sort Newest/Oldest/Most used, dedupe bumps count; exclusion note next
   to count. Keeps updating live on chip add (not per keystroke).
10. Backup: LaptopSync backs up ALL app UserDefaults keys (except server address) instead of a hand list.
Server: fixes above + fix-on-sight path heal by hash + nightly BelowNormal path sweep (offline list, never delete).
Bigger separate step (ask): Immich-style identity by hash + Everything-polled move tracking + offline state; full
content hash (xxHash) of all images overnight into hash_db\hash_db.sqlite (owner said yes to hashing all; schedule
not confirmed; file reads approved for this job only). Separate ask: DOpus Apply Label button CAT_MAP -> label_groups.txt.

## (older) NEXT SESSION (updated 2026-11-08 night, after IPA e672152)
Done since the list below: items 1-3, 5, 6 (back button, All filters drawer, search rework, chip scope, history). IPA e672152, NOT phone-tested.
- Phone checks (#74 stays open until done): #74 item 14 viewer jump (best guess fix); mix card + Unlabeled thumbs (web CSS fix eed5fd9 unchecked on Safari, app covers not looked at); #72 char chips with char gen running.
- Left from the plan: 4. character picker (ask owner: waifulist source, exact V3/V5 copy format); V3 char filter backfill with char gen `detectchar` over ~48k V3+V5 prompts (heavy: time 100 calls first, ask; server only, no IPA needed); sidebar 4th tab remainder (prompt ids, "In this view / All" switch); stale UI tests.
- Older open: V3 char filter gaps (overlaps backfill), v4.5/v4 search split (owner's call), siblings/stack view, PR #1 merge (owner).
- New issues not covered yet: #77 series chip slow in web Unlabeled, #76 char detection sweep, #75 invalid mix ids.
- Speed / wrong-label issues still open: #70 slow thumbs, #68 V5 in v4.5 drawer, #67 slow prompt ids, #65 label latency, #64 V5 quick tags into V3 txt, #46 / #55 V5 mixes and test mixes in wrong section. 26 open issues total (#45-#77).

## (older) NEXT SESSION list (2026-11-08)
#74 is fully built (IPA 940b410). Build the plans in this order, one commit per feature on `webapp-port`,
compile-only CI every 4-5 features, ONE IPA at the very end (not before everything below is done):
1. Back button: chevron far left of the grid header (only when there is somewhere to go back), breadcrumb trail under the title. Spec in "2026-11-07 (late)" below.
2. Sidebar 4th tab: DOpus labels, mix ids, characters, prompt ids, grouped like Filters, counts, "In this view / All".
3. Search rework (v0.7 plan further down): facet chip row, live grid on the spot, typed words as removable tokens, All/Any switch, suggestions while typing. Server `/search` + `/searchfacets` already live.
4. Character picker: new server `GET /charlist` (test live on 8899 first), cached on the phone, sections Favorites/Recent/My used/Waifulist/Danbooru, A-Z rail, long press Copy V3/V5.
5. Viewer chip scope: long press = This view / Everywhere / Copy, Settings default per chip type.
6. Album bar history (HashPhotos style): long press title -> Recent views, More history sheet.
Also: fold in open issues #72, #71, #70. Verify on the phone: #74 item 14 (viewer jump) fix was a guess (viewer resumes by path if rebuilt), could not reproduce.

## 2026-11-08 (night) - back button, chip scope, history, V5 in search index, #72 (IPA e672152, run 42527610300, NOT PHONE-TESTED)
- IPA `ios apps\MixGallery\MixGallery.ipa` = e672152; previous in `past versions\MixGallery 0.9 940b410.ipa`.
Plain summary: back button + trail, viewer chips hold menu (This view / Everywhere / Copy) with Settings defaults, title menu history, V5 all-albums search on the index, one chip per character.
- 737e96a back button (tap = previous view, hold = trail; filter/chip changes are steps, sort is not).
- 262d36d chip scope; e672152 `AlbumHistory.swift` (title menu: All albums, Recent views, More history..., Settings; 100 kept).
- d584ac5 + gallery f385a2d: V5 is ver=v5 in search_index (16,691 imgs), /search applies ON hide-everywhere presets (was missing for every version); counts within ~1% of old routes.
- 5767b39 + gallery e615c2d: chips from char gen `detectchar` per v4 char box (one call on V3 captions), names gated by `_is_trusted_char_name` which now also trusts `character_tag_db_names.json` (36,545 tags from character-tag-database.html). Char gen down -> old single name; server skips char gen 60 s after a refused call. NOT verified with char gen running.
- gallery eed5fd9: web mosaic covers `minmax(0,1fr)` rows (#71), sw cache v61. Not checked on iPhone Safari.
- Left: character picker (needs waifulist source + V3/V5 string format), V3 char filter backfill with detectchar (heavy, ask first), then ONE IPA.

## 2026-11-08 (late) - Drawer All filters + search rework (COMPILED in CI run 42523344784, no IPA, NOT PHONE-TESTED)
Plain summary: the Tags drawer has a Poses / All filters switch; Search has AND/OR/NOT terms, suggestions, a live grid and saved/pinned searches.
- 3b30330 `DrawerFilters.swift` (new) + `MixGalleryApp.swift`: All filters mode = every Filters group for the open view (album, label, All albums), tick = include, X = exclude, collapsible groups, Text/Dates boxes. Other views (pose picks, mixes) show a note: no facets route for them (follow-up if wanted).
- 3b30330 `Prefs.swift`: Settings > Order > "Drawer filter groups" (drawer only). Not added to LaptopSync keys.
- 778a2a5 `SearchTab.swift` + `Source.swift`: terms with op badges (tap cycles AND/OR/NOT, type `-x` NOT, `|x` OR), suggestions from memory, facet chips (version, Character, Series, Pose, Mix, Favorites, pinned), grid in place, Save / Pin, Saved sheet (pinned, saved, bookmarks). `FilterState.expr/exprText` are Optional so old bookmarks decode unchanged.
- Server gallery 46e8b91: `/search` + `/searchfacets` take `expr` JSON, runs on the index (39-133 ms live). Not on V5 (`/v3globalfilter`): operators are 4.5/V3.
- Build order left: 4. Character picker, 5. Viewer chip scope, 6. Album history; back button + sidebar 4th tab (now partly covered by All filters). ONE IPA at the end.

## 2026-11-08 - #74 done, IPA 940b410 (CI run 42436045072, NOT PHONE-TESTED)
Plain summary: every #74 item is now in the IPA. Added since f2d8452: Filters button where the pose icon was (works in drawer views), File info (viewer More), Copy to PC clip gesture action, bookmark Rename, mix note + tags in the mix sheet, vibe toggle next to char ref, Unlabeled Album options Character + Impaint/body pickers, drag-select in the Prompt sheet (`SelectableText`), mix cards sort Most used / Name / Style, album/mix covers clipped (no overlap). Previous IPA in `past versions\MixGallery 0.9 f2d8452.ipa`.
- Next per build order: the plans (back button, sidebar 4th tab, search rework v0.7, character picker, chip scope, album history).

## 2026-11-07 (night) - #74 bug round, IPA f2d8452 (CI run 42435364891)
Plain summary: stuck label pill, made-up Body labels, Save to Photos name, character chip, missing sort in drawer/chip views, viewer jumping, filmstrip blank thumbs and Cancel in label search are fixed. IPA `ios apps\MixGallery\MixGallery.ipa`; previous in `past versions\MixGallery 0.9 67264fc.ipa`.
- App: 1544b3f retry drops server-refused label changes; 811e88f Body menu from /labels sections; e37fad8 originalFilename; Sort button for .posetag views; viewer resumes by path if rebuilt (Opened.token, ViewerVC.resume); thumbs batch failure -> singles, 90 s timeout; Cancel removed from LabelPickerSheet / PosePickerSheet.
- Server (gallery e4cb0d9, a249fbe, live 8899): V3/V5 char filter falls back to the v4.5 char logic (_resolve_char_query / _row_matches_resolved) for rows without hash chars; /xalbum char matches full chip names; /posetag_imgs takes sort=.
- Item 14 fix is a best guess (could not reproduce without the phone). Item 16 "album thumbs in mix cards and Unlabeled" not done (unclear ask). Still open from #74: 1, 4, 5, 6, 8, 9, 10, 12, 13.

## 2026-11-07 (late) - UI rework plans agreed in mockups (NOT BUILT, no IPA yet)
Plain summary: selection bar split done in code; everything else below is planned, waiting for the owner's go. Build one IPA when the round is done.
- DONE f81bdf1: selection bar old "more" renamed "labels" (undo, add/remove label, quick tag; tap = add label); new "more" = copy, queue for job, Immich album, save to Photos, clear selection. Not compiled.
- Back button: chevron at far left of the grid header, before the sidebar button; drop the figure.stand icon from the header (pose drawer stays in the sidebar Tags tab). Shown only when there is somewhere to go back to. Breadcrumb trail under the title, tap a crumb to jump back levels.
- Sidebar 4th tab: DOpus labels, mix ids, characters, prompt ids, grouped like Filters, counts for the open view, "In this view / All" switch. Tap = filter the open view (prompt id, album, Unlabeled), tick = multi.
- Search rework: v0.7 plan below (facet chips, live grid on the spot, typed words as removable tokens, All/Any switch, suggestions above the grid while typing).
- Character picker: new `GET /charlist` on 8899 = all ~30k names once (gzipped, version stamp), each with sources (mine + count, waifulist, danbooru + posts) and ready V3 and V5 strings (same formats as char gen settings page). Phone caches it, searches in memory. Sections: Favorites, Recent, My used chars, Waifulist, Danbooru; source chips on top; A-Z rail; search = one merged list with source badges. Long press: Copy name, Copy as V3, Copy as V5, Favorite, Show images.
- Viewer chips scope: tap = current view (as now); long press = This view / Everywhere / Copy; Settings default per chip type (e.g. mix = Everywhere); This view / Everywhere switch on the filtered result.
- DONE 071c2bf (+ server ceb6524, live): slideshows (selection More > Play / Save as slideshow -> `temp file lists\mix gallery slideshow txts\slideshow_<date>_<name>.txt`; Settings > Saved slideshows plays them) and grid long press menu customizable in Settings > Order (first 6 shown). Not compiled.
- Album bar history (HashPhotos style): long press the title -> native iOS menu: All albums, Recent views > (expands in place: last ~10 views with icon per kind, reopen with filters/sort/scroll), More history... (full list sheet by day, search, swipe remove, keep 100), Settings.
- BUILD ORDER for the next session (owner approved 2026-11-07):
  1. Bugs first (#74 items 2, 3, 7, 11, 14, 15, 16 filmstrip/thumbs), then features, then the plans above (back button, sidebar tab, search, char picker, chip scope, album history).
  2. One commit per feature, only that feature's files, pushed to `webapp-port`.
  3. Compile-only CI check every 4-5 features (no IPA), so a break is pinned to a few commits.
  4. Server routes tested live on 8899 with real calls before the app uses them.
  5. Before each commit: diff against the CLAUDE.md iOS self-check (real type names, switches complete, new files in the build).
  6. One full IPA build at the very end.
- DONE 2026-11-07 (night), not compiled: #74 item 2 (1544b3f, retry queue drops changes the server refused, ok:false), item 15 (811e88f, Body menu = real DOpus Body labels), item 7 (e37fad8, Save to Photos keeps filename), item 3 server-side (gallery e4cb0d9, live on 8899: V5 char filter uses the v4.5 char logic, Unlabeled albums match full chip names). Next: compile-only CI check (8 commits uncompiled), then items 11, 14, 16.
- DONE since: d9746bf grid centers the image the viewer closed on (matches web `closeModal`), not compiled. #74 item 16 scroll part is covered by this.
- #74 checklist (must be done before the next IPA):
  1. Pose drawer view lost the Filters button: put Filters where the figure (pose drawer) icon is; drawer lives in the sidebar only.
  2. "1 label change(s) stuck - retry" pill stays stuck on every view; fix the stuck queue.
  3. Character chip (viewer) opens "No images" for every character (V5 tohsaka rin, v4.5 byleth): fix character match/detection.
  4. Allow selection inside the Prompt sheet sections.
  5. Unlabeled Album options lack Character and Impaint/body quick tag toggles (web has them).
  6. Generate sheet: add "use this image as vibe" toggle next to char reference.
  7. Save to Photos saves a generic name: keep the real filename.
  8. Viewer More menu: add File info (filename, date, path on disk).
  9. Viewer gesture action list: add Copy to PC clip.
  10. Bookmarks: let me name them.
  11. Sort button missing in the top bar for views opened from the pose drawer and from chips: sort always in the top row.
  12. Mix card detail sheet: show the mix note.
  13. Mix cards: sort by mix style tags / style labels.
  14. Labeling in a prompt chip view jumps the viewer to another image; any tap (e.g. double tap -> Generate) also jumps to a random image.
  15. Label menu buttons show wrong names (body shows "overweight" not the real label): only real DOpus labels, no made-up ones.
  16. Title items: album thumbs in mix cards and Unlabeled, remove Cancel in label search, filmstrip stops showing thumbs after a point, grid scroll spot not restored after leaving the viewer (web does it).
- Open issues to fold in: #74, #72, #71, #70.

## 2026-11-07 - sorts fixed, V3/V5 mix ids, chips narrow the current view (67264fc, NOT PHONE-TESTED)
Plain summary: sorting no longer reshuffles and newest/oldest is right everywhere; the V5/V3 mix chip shows
images; tapping any chip in the viewer narrows only the view you are in. Issues #73 and #69 closed.
- App: removed `GridModel.resort` call (it sorted only the ~200 loaded rows, then the server page reshuffled
  them); V5 global sorts send `flat=1` (`Source.swift` fetchPage); `applyViewerFilter` keeps album / label /
  Poses drawer / Unlabeled album and adds the chip as a filter (prompt chip = `pids`); posetag + xalbum fetches
  send mix/char/pid/label.
- Server (gallery 5cf0fd6, 90bdbc9): exclude-preset quick-tag check is one set lookup per row (album pages
  1.3 s -> ~0.2 s); `/v3globalfilter?flat=1` sorts across all albums; V3/V5 sorts now do mix, character,
  pose/meta label, rating, prompt id; V3/V5 mix ids per image from `nai_gens_labels.sqlite` via
  `backfill_mix_ids_v5.py` -> `mix_ids_v5.json` (V5 16,189/16,691; V3 via hash_db_v3 31,488/31,596).
- Build: temp public repo `ShadowXebec12/mixgallery-ios-build` (made private again after), run 42399661919.
  IPA `ios apps\MixGallery\MixGallery.ipa`; previous in `past versions\MixGallery 0.9 8b41a44.ipa`.
- Open: 22 V5 mixes (341 imgs) not in `mix_ids.json`; V5 character sort has no data (no hashes);
  4.5 album character/label sorts 0.6-0.8 s; `webapp-port` commits after 67264fc not pushed (GitHub unreachable).

## 2026-11-06 (evening) - v0.9 (branch `webapp-port`, bc38a66, CI run 42293173461, NOT PHONE-TESTED)
Plain summary: thumbs load like Immich (batched, ahead of the scroll, cached on the phone), V5 mix cards
show images, the sidebar Tags tab is now the web pose labels drawer, the Filters sheet fits every category
on screen, and the grid keeps your spot and per-album sort. IPA `ios apps\MixGallery\MixGallery.ipa` (0.9).
- Thumbs: cause was the app (one GET per tile, only when shown; ~90-200 ms each over Tailscale), not the
  server (cached thumb 7 ms, cache ~100% warm). Server: new `POST /thumbs` (gallery commit 2268fc3, body
  {"p":[...]}, reply = per path 4-byte length + webp). App `API.swift` ImageLoader: 4 batches x 30 in flight,
  look-ahead ~6 screens in scroll direction (`GridVC.updateLookahead`), unsent requests dropped on cell reuse,
  parallel decode, disk cache Caches/thumbs (trim at 1 GB), falls back to GET /thumb on an old server.
  Measured warm, 120 thumbs: 36 ms batched vs 147 ms singles (from the PC, not the phone).
- V5/V3 mix cards were empty: `/idsearch mix:<id>` only knows 4.5 ids. Cards now open their sample images.
- Selection bar: pose = plain tap opens `PosePickerSheet` (no repeat-last, no menu drag-select); Undo in More.
- Viewer chips (label/mix/char/prompt) open on top with Back (`applyViewerFilter` -> `PromptIdScreen`).
- Sidebar Tags tab = web pose drawer (`PosePick` in PosesDrawer.swift): scope v4.5/v3/v5/All, search, any/all,
  Clear, tick = multi, row = only this, red X = hide preset toggle, chips over the grid, empty = back.
  Toolbar figure.stand opens the sidebar on that tab. Meta/style groups no longer in the sidebar.
- Filters sheet rewritten (`FilterSheet.swift`, backup in Sourcesackup): 15 tabs in a 5x3 grid, label chips
  (tap: include, exclude, off), hide presets one row -> sheet, Clear/Apply at the bottom.
- Scroll anchor key ignores filters (except global search); per-album sort saved (`SessionState.saveSort`).
- UI tests are stale (ids changed). Open: #64 quicktags for V5 still send v3=1 from the app.

## 2026-11-06 - v0.8 web app port (branch `webapp-port`, COMPILED IN CI, NOT PHONE-TESTED)
Plain summary: the app got the web gallery's features from 10-24 to 11-05, plus the #6 repeat fix and
HashPhotos-style swipe-to-close. Built on the private school repo `nabilislam34/mixgallery-ios-private`
(the personal account has no Actions minutes); branch also pushed to `ShadowXebec12/mixgallery-ios`.
Mockups the owner approved: https://claude.ai/artifact/PBYdjGQyQ2yxNCm78GGhfr
- #6: `GridModel.reload` sets `loading` at once (a near-end scroll fetched page 0 again), appends dedupe by
  path, `GridVC.apply` reloads unless the new list is the old one plus more. Not the `/ids` rewrite.
- Viewer: chips wrap and shrink (`FlowView.swift`), quick tags own one-line row, prompt id chip first ->
  grouped-by-album view with Back (`PromptIdScreen`, `GridVC` album sections), "+ Label" recent 5 + tabbed
  sheet (`LabelSheet.swift`), swipe up/down closes (Settings swipe-up default is now "Close viewer").
- `LabelQueue.swift`: label undo (only real changes from `/label_batch` `changes`), retry queue, `/client_log`.
- Unlabeled tab = folder albums grid (`/xalbums`, `/xalbum`, `/xtags`, `/xworker`); old classifier groups in
  the Pose menu. Album list is fixed in `gallery_server.py` `XALBUMS` (new album = server edit + restart).
- Selection bar: HashPhotos icon pill (Settings > Selection bar; classic still there). Labels go through
  `/label_batch` 100 at a time. Discord preset = one `/regen_phone_batch` call.
- `Borders.swift` (Settings > Grid borders), label captions (View menu), `PosesDrawer.swift` (Poses drawer +
  exclude presets), Filters tabs Inpaint/Framing/Male/Body/Scene, mix mosaic/notes/More, Generate tabs
  (`GenTabs.swift`: UC/Negs via `/chargen ucfield`, templates, on/off flags, selective replace).
- Server: `ucfield` added to `_CHARGEN_CMDS` (gallery commit 05304fc), 8899 restarted.
- NOT done vs mockup: char sources tabs (#17), cref by thumbnail (#29), v3 SMEA (#33), Auto-Format cards,
  Jobs prompt editor (#43), per-album sort (#32), quick album switch (#57/#36), #39, #31, #52.
- UI tests are stale (pill bar ids, Unlabeled ids, viewer tag row, swipe-up default): fix before `[uitest]`.
- **DONE 2026-11-06:** 46a31f6 built (run 42248210676 attempt 4); `ios apps\MixGallery\MixGallery.ipa` is now 46a31f6,
  old 2f9bc42 build kept as `MixGallery_old_2f9bc42.ipa`. Next: phone test. History of the retry below.
  46a31f6 (undo only real changes, batch rating hides from Unrated, back swipe simultaneous, Unlabeled first
  load) never built: run 42248210676 on `nabilislam34/mixgallery-ios-private` failed 3x with "job was not
  acquired by Runner" (GitHub macOS arm64 capacity, not a code error). Retry:
  `GH_TOKEN=$(gh auth token -u nabilislam34) gh run rerun 42248210676 -R nabilislam34/mixgallery-ios-private`,
  then download artifact `MixGallery-ipa` over `ios apps\MixGallery\MixGallery.ipa` and update BUILDS.md (0.8 row = 46a31f6).
  Push to the school repo with the nabilislam34 token (see git credential.helper trick in recent_work_log / github_accounts memory).

## v0.7 Search UI Rework Plans & v0.6 CI Fix (from session `mix gallery app search ui rework`, logged 2026-10-25)

### 1. v0.7 Search UI Rework Plans (Immich-Style Faceted Search)
Replaces the legacy search flow (typing a text query -> category list -> tapping a row to jump away to a single-criterion grid).

- **Live Result Grid in Search Tab**:
  - Full rework: the Search tab embeds a live, debounced result grid that updates directly on the spot as facets are picked or toggled (no navigating away to a separate screen).
  - Queries hit the server search index (`search_index.sqlite` via `/search` & `/searchfacets`) for sub-second responses across the full catalog.
- **Top Facet Bar**:
  - Horizontal chip row at the top with dropdown pickers:
    - `[ Model ▾ ]` (4.5 / V5 / V3)
    - `[ Character ▾ ]`
    - `[ Mix ▾ ]`
    - `[ Mix group ▾ ]`
    - `[ Pose tags ▾ ]`
    - `[ 📅 Dates ]` (calendar date range picker)
    - `[ ♥ Favorites ]` toggle
- **Boolean Logic & AND/OR Placement**:
  - **AND/OR Segmented Switch**: Segmented control `Match: All (AND) / Any (OR)` placed in the top filter header beside/adjacent to the facet chip row (matches `filter-label-mode` in `Sources/FilterSheet.swift`, reusing `FilterState.labelOr`).
  - Switch is disabled and dimmed until 2 or more facets/labels are selected.
  - **NOT Operator Omitted**: Confirmed NOT logic is unneeded because label/tag exclusion already handles negative filtering ("NOT isnt rly needed as exclude works. just ANd/OR").
- **Backend Readiness**:
  - Server route `GET /search?ver=...&label=...&label_mode=or` already built in `gallery_server.py` and `search_index.py`, live verified on port 8899.

### 2. Live 8899 Server Restart & OR-Filter Verification
- 8899 gallery server restarted by exact PID: stopped PID 18908; `gallery_watchdog.ps1` (PID 18880) auto-relaunched it as PID 73876.
- Background search index rebuilt in 67s across 222,445 images.
- Verified live:
  - `label_mode=or`: `best riz style` (64,903) + `main styles` (46,511) - 0 (AND) = 111,414 (OR) in ~105ms.
  - Label OR searching is active and confirmed operational on the live server.

### 3. v0.6 CI Test 22 Fix (Branch `v06-bugfixes`, PR #2)
- **Bug**: `test22_SettingsShowsVersion` failed in CI (run 38163667299). v0.6 added three new sections (Viewer chips, Viewer buttons, Advance) above "Order" in `SettingsView.swift`, pushing `settings-order-tileButtons` off the initial screen on a fresh sheet open. The test failed asserting its presence before scrolling.
- **Fix**: In `Tests/UITests/MixGalleryUITests.swift`, replaced the premature off-screen element assertion with `need(app.navigationBars["Settings"], "settings sheet")`, keeping the existing 8-swipe scroll loop for `settings-version`.
- **Commit & CI**: Pushed commit `2248563`. GitHub Actions CI run `38180428311` passed all 25 UI tests green (0 failures).

### 4. Mac SSH Testing Environment & Headless Rules
- Machine: `Fatimas-MacBook-Air-2.local` (macOS 27.0.1, Xcode 27.0).
- SSH access: `ssh -b 192.168.1.4 iostest@192.168.1.8`.
- **STRICT HEADLESS RULE**: The Mac is actively used by someone else and must not be disturbed or interrupted.
  - Strictly NO Simulator GUI launches (`xcrun simctl boot` with GUI or `Simulator.app` window) that steal focus or show windows on their screen.
  - Headless CLI builds/tests (`xcodebuild`) only, operating exclusively within the cloned git repo directory.
  - No real personal image files or hash databases are stored or accessed on the Mac (mock server `Tests/mock_server.py` serves synthetic placeholder data like `fro000.png`).

## Mix cards Test toggle (2026-10-24, branch `mixcards-test-filter`, commit 61e0b7c, NOT BUILT)
`Sources/MixCards.swift`: `MixCard.test` decoded from the mix JSON (`"test": true`, set by the server
data and the daily harvest for test-folder mixes). New "Test" button next to Favs: off = test mixes
hidden, on = only test mixes. Swift not compiled on Windows; needs a build + phone check.
Backup: `Sources/backup/MixCards_20261024_before_test_flag.swift`.

## Web app features to port (added 2026-10-24, web gallery 8899 "Unlabeled" tab, NOT in the app yet)
Built in the web app (`gallery_fable_build\app.js`, `gallery_server.py`) while the app could not be
rebuilt (no GitHub Actions credits). Server routes are live on 8899, so the app only needs UI.
Full details: `gallery_fable_build\FABLE_HANDOFF.md`, section "2026-10-24 SESSION".
- **Unlabeled folder albums**: `GET /xalbums` (3 cards: api char gens best riz, ditto v4.5, ditto v5),
  `GET /xalbum?name=&tag=&rated=unrated|rated|5|all&page=&per=` (rows like `/pose`, plus `stars`, `tags`),
  `GET /xtags?name=&rated=` (pose tag counts). Album switch = 3-segment control at the top.
- **Rating writes XMP next to the image** for these folders (`POST /rate`, same as now). Rated images
  hide from the Unrated view at once; star count shows as a badge on each grid tile.
- **Filters as two dropdowns** (rating, pose tag) instead of a chip wall (chip wall lagged on iPhone).
- **HashPhotos-style selection bar**: top "N Selected" + select-all/exit; bottom icon pill with groups
  rate / fav / fix / pose / body / gen / more / clip. Tap = repeat last choice of that group, long-press =
  menu, tapping the open group again closes it. Groups: fix = Bad/Average/No Name/Cref/i2i only + all
  "Impainted"/"impaint needed ..."/"vX impainted in vY" labels; body = overweight, hyper thick, regular
  thick, pear-shaped, normal, bimbo lips, qos/spades, milfed up, glasses girl; pose = every other DOpus
  label, recent first, with search; gen = Regen / Regen actual / i2i / i2i+ref / Use Discord preset.
- **Use Discord preset**: `GET /phone_presets` (current /phonesettings + saved presets), then POST the
  image to `/regen_phone?saved=1&preset=<name>` (empty name = current settings). Picker when >1.
- **Viewer label buttons**: user-chosen DOpus labels as add/remove toggles (web keeps the list in
  localStorage `xa_label_buttons`; the app already has Settings > label buttons).
- **Tile buttons toggle** (per-tile P/Mix/B... off by default here) and portrait-aspect tiles.
- **Background new-image scan**: `GET/POST /xworker` {mode auto|manual, interval_min, threads, pause_ms, run}.
- iOS web fixes worth mirroring: selection mode must not block pinch-zoom; inputs 16px to avoid auto-zoom.

## Still open (as of 2026-10-11, after v0.5)

- [ ] Phone test of v0.5: chips, quick tag row, auto-advance. Edge taps and auto-hide are confirmed working on the phone.
- [ ] Pull request #1 (`viewer-chips-autohide`): owner reviews and merges. Not merged by the assistant.
- [ ] V3 character filter: many V3 character tags come up empty.
- [ ] v4.5 / v4 search split: needs the owner's answer on what the split should be.
- [ ] Siblings / stack view (Danbooru-style set of images, Immich-style stack): not started.
- [ ] Builds list: the commit behind `MixGallery_old_v0.3.ipa` was never recorded; `MixGallery_0.3_tabs_no_backup.ipa` is only "most likely" bfb2747. See `ios apps\MixGallery\BUILDS.md`.

## Next round (2026-10-19, NOT STARTED, plan approved by owner)

Full plan: `C:\Users\Zoro_\.claude\plans\i-told-u-to-lucky-crane.md`. Nothing has been edited yet, server or app.

### 1. Issue #6: repeats while scrolling, and Immich-style scrolling (approved, do first)
- Symptom (owner): select some images in the grid, scroll (no label, rating or sort change), and a run of 20-100 images repeats.
- Server ruled out: `/pose` for "ass pinup" (33,544 images), paged 200 at a time with sort `pid`, `pid:desc`, `prompt` and `prompt:desc`, returned 0 duplicate paths and 0 duplicate hashes, and the same page twice came back identical. `/search flat=1 sort=pid` had 0 duplicates over its first 12,000. `_pose_rows` reads a fixed jsonl, so the list does not shift.
- Cause is app-side, in page/append paging: `GridModel.run` / `loadMore` (`SourceView.swift`) and `GridVC.apply` (`GridVC.swift`, insertItems when the count grows). Not pinned down exactly. One race found: `reload()` does not set `loading = true` until its Task runs. The owner also wants scrolling as smooth and instant as Immich's.
- How Immich does it (read in the fork, `immich app fork\immich\mobile\lib\domain\services\timeline.service.dart`): the total count is known up front, the grid is sized to it at once, cells fetch by index from a sliding buffer, there is no appending, and `scrubber.widget.dart` gives a drag-to-jump scrubber.
- Plan:
  1. Server: new `GET /ids` in `gallery_fable_build\gallery_server.py` that returns the whole ordered, filtered list in one reply. Reuse `_pose_rows` + `_apply_filters` + `_apply_sort`, plus the index for global search. Leave the existing routes unchanged.
  2. App: `GridModel` makes one `/ids` fetch per source (no paging, `loadMore` removed). `GridVC.apply` does a single reloadData when the list changes. Add a right-edge scrubber, and cache the list per source on the phone with a background refresh.
  3. Tests: add `/ids` to `mock_server.py`, plus a UI test that selects 30, scrolls to the end, and asserts no duplicates.
- Needs a new IPA: new branch from `main`, PR, CI.

### 2. Issue #17: character picker sources (owner choosing between two options)
- Screenshot picker = `CharPickerSheet` ("Regen as character", `CharPicker.swift:45`). It shows crefs plus the `/genchars` favorites.
- The owner wants 3 tabs: (a) all their character clips (`/genchars?all=1`, 994), (b) Danbooru (full list, not just the 12 `charsuggest` matches), (c) MyWaifuList (`tampermonkey\mywaifulist_waifus_full.json`, 41,542 entries, names use underscores so convert them to spaces). Tabs need a new IPA. The owner asked to see a design preview before building; it hasn't been shown yet.
- No-IPA alternative offered: have `/genchars` return one merged list. Downside: `/genchars` also feeds MultiCharPicker and the Gen.swift favorites. Waiting on the owner's choice.
- `MultiCharPicker` lists cap at 400 rows until you type (`CharPicker.swift:202,208,214`).

### 3. Other open issues that are server-only (no IPA)
- #28: probably already fixed by the 10-19 v3-port restart; check from the phone.
- #30: mix card thumbnails (the home-screen shortcut part of #30 needs an IPA).
- #20: `/chargen` should answer right away while the gen runs in the background.
- Everything else open (#4, 5, 7-16, 18, 19, 21-27, 29) needs an IPA.

### 4. SSH Mac (memory `mac_ssh_ios_test_machine.md`)
- On 10-19 it couldn't be reached: 192.168.1.8 didn't answer a ping and SSH (paramiko bound to 192.168.1.4) timed out. Probably asleep or on a new IP.
- It still needs a one-time `sudo xcodebuild -license accept` from an admin account (`iostest` is not an admin) plus an iOS simulator install. Alternative: make `iostest` an admin. Until then, build on GitHub Actions.

## Branch rule (owner, 2026-10-11)

Every round of feature work goes on its own new branch cut from `main`, with a pull request. The owner reviews and merges it. Never commit feature work straight to `main`, and never merge the pull request yourself. `webparity` was merged into `main` on 2026-10-11 and is no longer the working branch. CI builds every branch; the simulator tests still run only when the commit message contains `[uitest]`.

## Latest round (2026-10-11, version 0.5, branch `viewer-chips-autohide`, pull request #1, CI run 38141542322: 20 tests, 0 failures)

All in `ViewerVC.swift`, with settings in `Prefs.swift` / `SettingsView.swift`. Not merged, not tested on the phone.

- Edge taps: one tap in the outer 22% of the screen goes to the previous or next image at once (`edgeTapped`, off while zoomed in). The one-finger tap gestures (double tap, triple tap) only fire in the middle now. Key `viewerEdgeTap`.
- Auto-hide: every control in the `chrome` list fades out after `viewerAutoHideSecs` (default 3, 0 = never). Any touch restarts the countdown (`bumpChrome`, called from the gesture delegate). One tap in the middle shows or hides them (`centerTapped`).
- Chips at the top (`chipScroll`): pose labels, mix id, character, style labels. Data: the row's own `mid` and `labels` first, then `/imglabels`, `/quicktag_membership` and `/prompt` (`mix_id`, `character`), 180 ms after the image settles, cached per path (`metaCache`, cleared past 300). A tap calls `onFilter`, and `SourceView.applyViewerFilter` filters the grid; a view that cannot be filtered opens a search of every album. Keys `viewerChipPose`, `viewerChipMix`, `viewerChipChar`, `viewerChipStyle`.
- Buttons near the bottom (`tagScroll`): up to five quick tags (`viewerQuickTagKeys`, comma list) plus picked labels (`viewerLabelButtons`, one per line). Tap adds, tap again removes. Key `viewerQuickTags` turns the row off.
- Auto-advance: `viewerAdvanceRate`, `viewerAdvanceFav`, `viewerAdvanceLabel` (all off by default). Only when something is added with the viewer's own controls.
- Tests 18, 19, 20 cover these. The test launcher sets `viewerAutoHideSecs=0` so the controls never fade during the other tests.
- IPA: `ios apps\MixGallery\MixGallery.ipa` is 0.5 (built from this branch); the previous build is `MixGallery_old_v0.4.ipa`.
- Still open on the kanban: V3 character filter, the v4.5 / v4 split (needs the owner's answer), siblings / stack.

## Earlier round (2026-10-11, version 0.4, commit 1110a56, CI run 38112449395: 17 tests, 0 failures)

- Search is answered by a search index on the PC: `gallery_fable_build\search_index.py` builds `search_index.sqlite` (only when a source file changed). The app's global search calls `GET /search` (page of 200; `ver=v3`; `flat=1` when a sort is set; `group=char` for a series search) and the filter counts call `GET /searchfacets`. The reply's `ms` field is the server's own time for that search.
- Character names from the server have no album folder prefix any more (`makise kurisu`, not `00 makise kurisu`).
- Sort: top-right button on every grid that supports filters (`SortOption` in `Source.swift`). The filter sheet has no Sort tab.
- Jobs > Queue characters: `MultiCharPicker` in `CharPicker.swift` (multi-select with check marks; lists: character refs, favorites, character clips from `/genchars?all=1`, gallery characters, V3, Danbooru matches). `CharField` adds a Pick button to the single character fields.
- Mix cards: tapping a card opens `MixPager` (that mix's images; swipe sideways or the arrows for the next mix). The small info button on the card opens the old detail sheet.
- Wiki: Snippets is the first chip; each snippet row shows up to 3 thumbnails that open its sample images (`/wikisnippet`).
- IPA: `ios apps\MixGallery\MixGallery.ipa` is 0.4; the previous build is `MixGallery_old_v0.3.ipa`.
- Open: the "v4.5 and v4 search shouldn't be together" card (the gallery has no V5 images and no model marker, so nothing was split; ask the owner what the split should be), V3 character parsing, siblings/stack, phone test of 0.4.

## Simple version

Mix Gallery is a native iPhone app that is a remote control for the gallery server on the PC (port 8899). The PC does all the real work (generation, labels, file lookups, char-gen jobs). The phone app shows the grid, filters, full screen viewer, search, job control and the wiki. There is no Mac: GitHub Actions builds the app in the cloud, you download an IPA file, and Sideloadly installs it on the phone with a free Apple ID. Twelve automated simulator tests pass. The app has not been tried on a real iPhone yet.

## Current state

**Built**
- Native SwiftUI shell with a UIKit collection view for the grid and the viewer. Not a web wrapper.
- Version 0.3, bundle id `com.shadowxebec12.mixgallery`, iOS 16 or newer.
- Ports the web gallery's features and adds char-gen job control (Jobs tab).
- Four bottom tabs: Albums, Search, Jobs, Wiki.

**Verified**
- 12 of 12 XCUITest cases passed in an iOS Simulator against the mock server (last run: 12 passed, 0 failed).
- The mock server's response shapes were checked against the live 8899 server.
- The CI `build` job compiles the app unsigned (about 30 s).
- The IPA was built from `webparity` commit bfb2747 (CI run 38095758860).
- The new server routes were checked live on 8899.

**Not verified (nothing has been tested on a real iPhone yet)**
- Scroll smoothness and edge swipe feel.
- Real server data volumes (the tests use the mock server).
- Shortcuts actions.
- Home Screen quick actions.
- The save to Photos permission prompt.
- Real char-gen commands.

**Branches**
- `main`: old v0.1 line. Not updated with the current work.
- `webparity`: current work. Merging into `main` has not been done.

## Where things are

- Source folder: `C:\Users\Zoro_\Documents local backup of HDD\00000 python scripts\mix gallery ios app\` (XcodeGen `project.yml`, `Sources\*.swift`, `Tests\`, `.github\workflows\build-ios.yml`).
- Repo: https://github.com/ShadowXebec12/mixgallery-ios (PRIVATE, owner's personal account ShadowXebec12).
- Current IPA to sideload: `C:\Users\Zoro_\Documents local backup of HDD\ios apps\MixGallery\MixGallery.ipa` (built from `webparity` commit bfb2747, CI run 38095758860).
- Previous IPA kept beside it: `C:\Users\Zoro_\Documents local backup of HDD\ios apps\MixGallery\MixGallery_old_v0.1.ipa`.
- Design mockups the owner approved: https://claude.ai/artifact/TEew4w53c8TnYki9noSfKv
- Server file edited for this app: `C:\Users\Zoro_\Documents local backup of HDD\00000 python scripts\posting automation\prompt db\gallery_fable_build\gallery_server.py`.
- Server backups of that file (in `gallery_fable_build\backup\`), all dated 2026-10-10: `gallery_server.py_20261010_*_before_crefs`, `_before_mixnames`, `_before_mixgroups`, `_before_labelmerge`, `_with_labelmerge_reverted_away`, `_before_app_routes`.
- Wiki note: `3. NovelAI Prompt Database & Gallery\Mix Gallery iOS App.md` in the LLM wiki.

## How to build and install

There is no Mac. The build runs on GitHub Actions.

1. Commit and push to `webparity` (see "How to push"). Add `[uitest]` to the commit message if you want the simulator tests to run too.
2. GitHub Actions workflow `build-ios.yml` runs on the `macos-15` runner. It runs `brew install xcodegen`, `xcodegen generate`, then `xcodebuild` unsigned. It zips `Payload/MixGallery.app` into `MixGallery.ipa` and uploads it as the artifact `MixGallery-ipa`.
3. Download the artifact (use the GH_TOKEN prefix from "How to push"):
   `gh run download <run id> -R ShadowXebec12/mixgallery-ios -n MixGallery-ipa`
4. Install: drag the IPA into Sideloadly and sign in with a free Apple ID.
   - A free Apple ID re-signs apps every 7 days.
   - A free account allows at most 3 sideloaded apps. The three are ClipPiP, Immich Custom and Mix Gallery.
   - Installing over the old copy keeps the app settings.

## How to push

The global git identity and the Windows credential manager on this machine belong to the school account. A plain `git push` to the private repo fails with "Repository not found". The repo has a local identity set to ShadowXebec12.

Push with the personal token in the URL (run in Git Bash):

    git -c credential.helper= push https://x-access-token:$(gh auth token -u ShadowXebec12)@github.com/ShadowXebec12/mixgallery-ios.git webparity

Prefix every gh command with the personal token:

    GH_TOKEN=$(gh auth token -u ShadowXebec12) gh run list -R ShadowXebec12/mixgallery-ios

Never use the school account (nabilislam34) for this project.

## How the tests work

- `Tests\mock_server.py`: a pure Python mock of the gallery server. Its response shapes were checked against the live 8899 server. It records every POST at `/_log`. In CI it listens on port 8899. Locally, the test servers ran on port 18899.
- `Tests\UITests\MixGalleryUITests.swift`: 12 XCUITest cases that drive the real app in an iOS Simulator.
- CI job `uitest` costs macOS minutes on a private repo, so it runs only when the commit message contains `[uitest]`, or on a manual dispatch. The plain `build` job always runs.
- App launch hooks used by the tests:
  - `-uiTestReset` wipes saved settings.
  - `-uiTestSet key=value` stores one setting.
- The 12 tests cover:
  1. Default server URL when an empty one was saved.
  2. Bottom tabs, edge swipe sidebar, tag groups, tap to filter, X to exclude.
  3. Paging, thumbnail shapes, per-image buttons toggle.
  4. Filter sheet include and exclude.
  5. Multi-select and batch rating reaching the server (checked after relaunch).
  6. Viewer filmstrip, rating, favorite, slideshow, selection kept after closing the viewer.
  7. Prompt sheet readable with no raw JSON.
  8. V3 albums, mix groups, mix cards.
  9. Global search by character and by filename.
  10. Jobs: run, save as job, run saved job.
  11. Wiki tags and copy as randomizer.
  12. Assignable gesture (double tap = favorite).

## Architecture (one line per source file)

- `MixGalleryApp.swift`: app entry, bottom TabView (Albums, Search, Jobs, Wiki), Albums tab with the swipe-in sidebar, bookmarks sheet, sidebar (albums, tags, mixes, 4.5 vs V3 switch, tag groups, X to exclude).
- `SourceView.swift`: one grid screen (filter chips, grid, toolbar with filters, select and view options popup), paging model, selection and the batch action bar, label and Immich album pickers.
- `GridVC.swift`: UIKit collection view grid, thumbnail shapes (square, 2:3, full image), pinch for columns, optional per-image buttons (heart, select, stars).
- `ViewerVC.swift`: full screen pager with zoom, filmstrip, star rating, favorite, slideshow, select button, assignable gestures, menu.
- `FilterSheet.swift`: filters panel (tag tap = include, X = exclude, pose vs meta labels, characters, series, mixes, chunks, styles, quick tags, text, dates, sort).
- `Source.swift`: FilterState, Source (album, label, mix, query, global, paths), page fetching, facets, label catalog, ratings store, bookmarks, pinned filters.
- `Gen.swift`: generation options and sheet, sends POST /regen exactly like the web gallery, watches /regen_status.
- `ImageTools.swift`: /chargen helper, save to Photos, randomizer text rules, labels and quick tags sheet, pose list sheet.
- `SearchTab.swift`: global search tab, recent searches.
- `JobsTab.swift`: char-gen status, Run / Stop / Resume / Clear, account switch, saved jobs, queued images, job forms.
- `WikiTab.swift`: wiki by album or all albums, sections, snippets, randomizers, prompt families, sample images.
- `MixCards.swift`: mix card view (v4.5 / v3 / v5), family filter, favorites, copy mix text, sample images.
- `SettingsView.swift`: settings page, gesture pickers, drag-to-reorder lists.
- `Prefs.swift`: gesture actions, order lists, JobQueue, Router (deep links), test hooks.
- `Intents.swift`: Shortcuts app actions and Home Screen quick actions.
- `PromptSheet.swift`: readable prompt sections with copy buttons, quick copy row.
- `CharPicker.swift`, `MixPicker.swift`: character picker with char-ref thumbnails; mix picker with chunk names and groups.
- `API.swift`: models, URL building with repeatable query items, JSON helpers, clipboard helper (also sends copies to the PC), image loader with memory and disk cache.

## Server routes the app uses

Existing routes:

`/poses`, `/pose`, `/v3poses`, `/v3pose`, `/labels`, `/v3labels`, `/labelfilter`, `/globalfilter`, `/v3globalfilter`, `/seriesfilter`, `/facets`, `/v3facets`, `/styles`, `/chars`, `/series`, `/genmixes`, `/genchars`, `/idsearch`, `/promptsearch`, `/prompt`, `/v3prompt`, `/thumb`, `/img`, `/fav`, `/rate`, `/label`, `/imglabels`, `/quicktag_append`, `/quicktag_remove`, `/quicktag_membership`, `/poselist_names`, `/poselist_add`, `/poselist_remove`, `/poselist_membership`, `/immich_albums_phone`, `/immich_add_paths`, `/clip_paths_pc`, `/clip_text_pc`, `/copyimage`, `/regen`, `/regen_status`, `/wikialbum`, `/wikirandom`, `/wikifamilies`, `/wikifamily`, `/wikitag`, `/wikitag_all`, `/mixes.json`, `/mixes_v3.json`, `/mixes_v5.json`.

New routes added 2026-10-10 in `gallery_server.py` (all verified live on 8899):

- `GET /crefs`: characters that have char-ref images, read from `novelai director\nai_char_refs*.json`. Returns `{chars:[{name, mode, count}]}`.
- `GET /cref_thumb?c=<char>&i=<index>`: thumbnail of one registered ref image. Only files listed in the registry can be served.
- `GET /genmixes?names=1`: adds `name` and `group` to each mix.
  - Name: the prompt-chunk label (chunk expansion, then `prompt_sections.artist_mix_section`, then `_MIX_KEY_TO_ID`; a trailing mix id on the label is stripped; all 159 chunks resolved to 131 ids). If there is no chunk label, the name is the first three artists plus `+N`.
  - Group: `chunk`, `v5`, `v45` or `v3`. The chunk group wins, then v5, v45, v3 (whichever mixes*.json file lists the mix).
  - Live counts: chunk 109, v5 472, v45 4585, v3 2117, out of 7283.
  - Plain `/genmixes` (no `names=1`) is unchanged, so iOS Shortcuts are not affected.
- `POST /chargen`: body `{cmd, args, account?}`. Forwards one char-gen control command through the existing `_charg_cmd`, but only for commands in the allowlist `_CHARGEN_CMDS` (status, stop, clearqueue, run, resume, chars, clearchars, addchar, toggle, set, exclude, genseries, serieslist, serieschars, genfilelist, charsuggest, gettemplate, cleartemplate, clearref, listtemplates, loadtemplate, savetemplate_named, vibe_clear, editvibe, vibedefault, editcref, upscale, mixfallback, macrosearch, detectchar, charref, vibe_register, setcref, settemplate, getprompt, pose). Anything else returns `{"ok": false, "error": "command not allowed: ..."}`. Account is `default`, `alt` or `v5`.
- `GET /wikitags?section=&q=&album=&limit=`: tags of one wiki section, for one album or across all albums. It exists so the phone does not have to download the whole wiki index (the full `/wiki` response is about 55 MB).
- `GET /wikisnippets?type=&album=&q=&limit=`: multi-tag snippets of one type for one album, without the hash lists.

Label loading change (`_load_img_labels`):

- Old behavior: read only the newest `*.tsv` in `...\00 image lists and prompts\temp file lists\00 dopus labels`.
- The newest file became `shoota and todd labels as of 10_5.tsv`. It has no Modified column, so it parsed to 0 rows and emptied every tag. `/labels?counts=1` returned `{}` and `/labelfilter` said "unknown label".
- Current fix: use the newest TSV that parses to more than 0 rows. That is `v4.5 labels 7_7.tsv` (190k images, 108 tags with counts).
- Consequence: V5 labels from the shoota/todd and ditto v5 exports are NOT loaded yet. See "Open bugs flagged elsewhere".
- A full merge version (all exports, newest wins only for the same filename, both column layouts, junk guards) is saved in `backup\gallery_server.py_20261010_182111_with_labelmerge_reverted_away`. It is not live.

## Feature list by tab

**Albums**
- Swipe from the left edge (or tap the handle) to open a floating sidebar with Albums, Tags and Mixes.
- A 4.5 vs V3 switch.
- Tags grouped as Pose labels, Meta labels and Styles. Tap a tag to filter. Tap X next to a tag to exclude it.
- Mixes shown with chunk names, split into Chunk names, V5, 4.5 and V3.
- Grid: pinch for columns, active filters as removable chips, a filters button, a select button, and a top-right view options popup.
- View options: thumbnail shape, columns, buttons over images (off by default), mix card view, slideshow, bookmark this view, keep filters when switching albums, album tags, random prompt.
- Selection bar: select all, clear, copy names / paths / hashes, fav, rate, quick tags, add label, remove label, generate (Regen, Regen actual, i2i, options), queue for job, Immich album, PC clip, save to Photos.
- Viewer: swipe between images, pinch zoom, swipe down to close, filmstrip, star rating, favorite, slideshow (1 to 60 s), select button (selection is kept when the viewer closes).
- Viewer menu: prompt info, labels and quick tags, pose list, share, save, copy to PC, copy name / path / hash, register as char ref or vibe, queue for job, generate.
- Viewer gestures: double tap, swipe up, long press, two-finger tap and triple tap each run an action picked in Settings.
- Filter sheet: tags tap = include, X = exclude, pose vs meta labels, characters, series, mixes, chunks, styles, quick tags, text, dates, sort.

**Search**
- One box searches all albums by filename, hash, prompt id, mix id, character, tag, series, mix or album.
- Recent searches and bookmarks.

**Jobs**
- Live char-gen status.
- Run / Stop / Resume / Clear.
- Main / Alt / V5 account switch.
- Saved jobs, each with a Run button.
- A queue of images to send as one job.
- Forms: queue characters, gen a series, gen from a filelist or from queued images, toggles and settings, templates / char ref / vibe, any command.
- Every form has "Save as job".

**Wiki**
- Pick one album or all albums, then Face / Clothes / Background / Body / Pose / Sex acts / Male tags.
- Snippets, randomizers, prompt families, random face / pose / clothes.
- Pick several items and "Copy as randomizer" (format `||a|b|c||`, same rules as the web gallery).

**Shortcuts and Home Screen**
- URL scheme `mixgallery://`: `album?name=`, `label?name=`, `search?q=`, `jobs`, `job?name=<saved job>`, `wiki?album=`.
- Shortcuts app actions: Open Album, Open Wiki, Open Jobs, Search, Run Saved Job.
- Home Screen quick actions: Albums, Search, Jobs, Wiki.

## Settings and saved data keys

All stored in UserDefaults.

- Display and general: `server`, `thumbShape`, `columns`, `tileButtons`, `showCount`, `showFilmstrip`, `showViewerStars`, `slideshowSecs`, `mixCardsVersion`.
- Generation and char ref: `i2iStrength`, `crefMode`, `crefStrength`, `crefFidelity`, `chargenAccount`.
- Filters and sending: `pinFilters`, `sendToPC`.
- Job queue: `queueJobCmd`, `queueJobMode`, `queueJobChar`, `job_queue_paths`, `saved_jobs`.
- Gestures: `gesture_doubleTap`, `gesture_swipeUp`, `gesture_longPress`, `gesture_twoFingerTap`, `gesture_tripleTap`.
- Drag-to-reorder lists: `order_promptSections`, `order_viewerMenu`, `order_batchActions`, `order_tagGroups`.
- Saved views and searches: `view_bookmarks`, `pinned_filters`, `recent_searches`.

Launch arguments like `-key value` override saved settings and the app cannot change that, so tests set values with `-uiTestSet` instead.

## Known gaps and next steps

- Test on the real phone and fix what feels off (scroll, edge swipe, real data volumes, Shortcuts, quick actions, Photos permission, real char-gen commands).
- Browsing Immich albums as a source inside the app is not built.
- The web gallery's theme chips and the cross-album snippet search are not ported.
- Gallery label loading still needs the full multi-TSV merge (priority bug, see below).
- Merging `webparity` into `main` has not been done.

## Open bugs flagged elsewhere

- Gallery label loading only reads one label file. V5 labels from the shoota/todd and ditto v5 exports are not loaded. The owner flagged the proper fix (merge all label exports) as a priority bug in `0 daily notes and ideas\pending tasks.md` and on the kanban. Shared files: the shoota/todd and ditto v5 files share 0 filenames with `v4.5 labels 7_7.tsv`.
- Do NOT merge these raw: `best riz styles imgs 6_23.tsv` (about one label per image) and `current imgs to i2i labels.txt` (folder paths used as labels).
- A single merged database of Everything Search columns plus DOpus labels is a separate high-priority pending task.
- The web gallery's iOS typing fix (`gallery_fable_build\style.css` and `app.js`, 16 px inputs on touch devices, `--kbd` for sheets) was made 2026-10-10 but not tested on a phone.

## Gotchas and mistakes to avoid

- Check `/labels?counts=1` after any restart of 8899. A restart re-reads the labels folder and can bring back the empty-tags bug.
- Restart 8899 only by exact PID. Its scheduled task `GalleryServer8899` relaunches it. The server sits around 1.3 to 1.5 GB RAM after warm-up, which is normal for it.
- Before editing `gallery_server.py`, copy the current file into `gallery_fable_build\backup\` with a timestamp.
- Do not reverse your own edits with git checkout or git restore. Those reset to the last commit.
- Read the web app's `index.html` and `app.js` first when porting a feature. The first native version left out many web features (filters, exclude, V3, selection, filmstrip, slideshow, ratings, readable prompt sections) and the owner had to list them.
- A blind label merge was reverted because the owner had not asked for it at that moment. He later confirmed the merge is the right design but wants it done as its own task.
- Compiling is not verification. Run the simulator tests (`[uitest]` in the commit message) before saying a build is ready.
- Test servers: start them with a tracked PID. Earlier, two mock servers were left on port 18899 because the shell's kill only stopped the wrapper. They were found by port and stopped by exact PID.
- SwiftUI: `.accessibilityIdentifier` on a container overrides the identifiers of its children unless `.accessibilityElement(children: .contain)` is added first.
- Push with the personal token every time (see "How to push"). A plain push uses the school account's stored credential and fails.
- Never run `python3` in Bash here (a hook blocks it). Use `python`. Write workflow files with the Write tool.
