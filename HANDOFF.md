# Mix Gallery iOS App: Handoff

Last updated: 2026-10-11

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
