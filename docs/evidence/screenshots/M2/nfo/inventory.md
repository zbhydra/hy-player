# M2.2b L-17 NFO/cover screenshot inventory

Generated: 2026-11-14 00:50 (local)
Path: `docs/evidence/screenshots/M2/nfo/`
HAP: `entry-default-signed.hap` SHA-256 `333f992cb2840dffc6707f4cd89434f019e9598bd0c3848b85e92e5065c694c6` (8,128,122 B), unsigned `cb0a7d7d22408a82e3823eb2a6c81a13f49ae3fa8ceeb0452c6d725dac204681`
Device: phone `127.0.0.1:10020`, UDID `454D55057494E05838360CB6B661D1FC04F3EA0189FD40656032500000000000`, 1320x2232, API 26.
All shots are raw `snapshot_display` JPEGs; no crop/retouch. System Picker UI is Chinese while the app locale is English (`lang=en-US`).

| File | Dimensions | Bytes | SHA-256 |
|---|---:|---:|---|
| phone-cover-applied.jpg | 1320x2232 | 159,724 | `156577f7533c1205406cf04d693b8101e8a15190593a8e155a45341905ae935e` |
| phone-cover-gallery-empty.jpg | 1320x2232 | 86,545 | `b582f7d9b0cd03707739773d39cca0091cd1577cf6d52c7f83f5f8d17dd13ccd` |
| phone-cover-replaced.jpg | 1320x2232 | 161,195 | `de431b8ce2280f6b23117a1d1d66c0e1e99f714723ac6bc6fe7f800227a5168b` |
| phone-cover-source.jpg | 1320x2232 | 153,496 | `ffafbb7e5f6426f8d0bb5e51b65f9dcc6bca502071a37fa11ecd47b8c02c078c` |
| phone-list-3lang-plot.jpg | 1320x2232 | 150,588 | `cb8ad19a6becacfe37b56229a28d53ae4b9105ebdcf2821b5ba1d3bb48ada464` |
| phone-list-long-title.jpg | 1320x2232 | 196,200 | `35bed95fa6c7a092a98bf4e2bbfcab713efbaf0050204b5167506057662ae162` |
| phone-nfo-error-encoding.jpg | 1320x2232 | 163,081 | `57a9531f7c27aca43b952cc0e710796364d0e1fc9eef7fb5233893a077989431` |
| phone-nfo-error-parse.jpg | 1320x2232 | 163,235 | `6dac0c43cc2c8ab523feb5108d1b52b075e535bf3a665f9a68ce3be1fa77f878` |
| phone-nfo-error-size.jpg | 1320x2232 | 162,798 | `422170225baf1c677ead9ed903742fc9beb93208863c42a6c4901276e19e472b` |
| phone-nfo-error-unsafe.jpg | 1320x2232 | 163,762 | `a4ad8478361b1852334212802c73a02e672532dab740f2aafe60a20ac918921d` |
| phone-nfo-imported.jpg | 1320x2232 | 162,070 | `35d1789e87862608cff3386d33e2cf1fe56cca1269c140ab6fb66b21db49e802` |
| phone-nfo-long-title.jpg | 1320x2232 | 170,222 | `5ea559a66a5fb91f36660fa87bf3757a694fb993ea4d427d840f90864fc28827` |
| phone-poster-3lang.jpg | 1320x2232 | 128,761 | `18f103f986c9790c2cc94f34b7e84f75b92749210301adb4feeebd57c85123c9` |
| phone-poster-metadata.jpg | 1320x2232 | 136,071 | `ff915fa5cda62096f24895b81e59189a543a2abd1299a8dac0cd61b9b4595b46` |
| phone-selection-2-items.jpg | 1320x2232 | 163,905 | `c55d6b10bbe15230bee607fdad5b5b3975d3e20a3597d456ad81542bd3b4e8b4` |
| phone-selection-actions.jpg | 1320x2232 | 160,554 | `03eb0eaba23d3d930f5b6e24ed1eb4ce626af18012cd8d6eec90aec6aeb56045` |

State notes (capture order; all after the 00:36 build9 install):

| File | Page/state |
|---|---|
| phone-poster-metadata.jpg | 01:08 after the post-extra build9 force-stop/relaunch: 千与千寻 (2001, ★9.3) and Big Buck Bunny (2008, ★7.8); circle/diagonal custom covers. |
| phone-poster-3lang.jpg | Scrolled wall: 君の名は。(2016, ★8.4) with custom cover; CN/EN/JP metadata. |
| phone-list-3lang-plot.jpg | List view: CN/EN/JP rows, year + genre + plot, long-plot ellipsis. |
| phone-selection-2-items.jpg (12:39) | 2-selected bar: Share / Private / Add to playlist / Delete / Exit all fully visible; no overflow at 64vp. |
| phone-selection-actions.jpg (12:41) | 1 selected; two-row bar: Import NFO / Choose cover first row; Share / Private / Add / Delete / Exit second row, all 44vp and visible. |
| phone-nfo-imported.jpg | Big Buck Bunny selected; toast “NFO imported: Big Buck Bunny”; normal title. |
| phone-nfo-long-title.jpg | 256-char title applied; toast truncated to 20 chars + “…” (still may wrap to two lines; P2). |
| phone-list-long-title.jpg | Long-title test applied to Big Buck Bunny: `2022 · 0:30 · 1.8 MB` + `Animation / Comedy` + plot two-line ellipsis; final state was restored to `valid_en`. |
| phone-cover-source.jpg | “Choose cover source” overlay: From gallery / From files / Cancel. |
| phone-cover-applied.jpg | Big Buck Bunny cover updated from files (`replaced=true`, target card visible top-right); toast “Cover updated”. |
| phone-cover-replaced.jpg | Big Buck Bunny cover replaced again; old cover file removed; target card visible. |
| phone-cover-gallery-empty.jpg | PhotoViewPicker opens (安全访问图库) with empty emulator gallery; photo path wired but no asset. |
| phone-nfo-error-parse.jpg | Malformed NFO: “Could not parse the NFO; the item was not changed”. |
| phone-nfo-error-unsafe.jpg | `xinclude_prefixed.nfo` (no namespace URL): DTD/ENTITY/XInclude rejection. |
| phone-nfo-error-size.jpg | `oversize.nfo` (2.27 MB): “NFO is larger than 2 MB and was ignored”. |
| phone-nfo-error-encoding.jpg | `gbk.nfo`: “Unsupported NFO encoding; convert it to UTF-8”. |

`phone-cover-gallery-empty.jpg` is UI evidence only; no photo was selected. Successful cover import/replace uses “From files”, sharing the same copy/posterPath writer (see evidence §4.4/§7).
