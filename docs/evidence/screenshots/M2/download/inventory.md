# M2.2c L-19 download screenshots (final build 5c4ca6cc)

Generated: 2026-11-15 18:55-19:20 (local)

HAP: signed `5c4ca6cc48f3c35ec63da64f5eb128802efdb86a9606943e8c03c478d9721c73` (8,421,209 B), unsigned `38562c8a25aa0561f9db47530fd2d6e03fc8119e38aac79c72cefb6cb857b270` (8,332,294 B), source `38904bb5c9a029edaa5833593713bfe3ec1a2cb7ac29b20b8cf9978cf4f51510`.

Device: phone `127.0.0.1:10020`, 1320x2232, API 26. Install/update time 2026-11-15 18:41:39, before every screenshot. Raw `snapshot_display` JPEGs; no crop/retouch.

| File | Dimensions | Bytes | SHA-256 |
|---|---:|---:|---|
| phone-download-404-retry-v14.jpg | 1320x2232 | 123198 | `c75026a8dec7d075d6bd80526c4b3014888b98b075824e24de4a915fabb5235c` |
| phone-download-404-v14.jpg | 1320x2232 | 128348 | `0f91e26ae9c5195670890f1f589159ebdb351a6608695ce5734bd826ea0b03a9` |
| phone-download-cap-v14.jpg | 1320x2232 | 112202 | `587161d3d7c0d30e17a7be99da7dc2346b6b094ba45167303544baca5a3de857` |
| phone-download-checksum-failed-v14.jpg | 1320x2232 | 122114 | `d745b532710b0ba33c968369e682b96a3f56135f8e0bf0b37e442557f5085664` |
| phone-download-completed-v14.jpg | 1320x2232 | 113547 | `780630783362530b3fea260cb0372db042c604b32dac3efcd2e7963897af6428` |
| phone-download-concurrent-v14.jpg | 1320x2232 | 103280 | `6ec805a2638bfbf2c2e31c646348fd73094ab33a6331caf1e5c53aa501f1e932` |
| phone-download-deleted-v14.jpg | 1320x2232 | 122056 | `d24d8310f66964ebf49a0acda77d16259b35ade248789ffee19071bec42155b9` |
| phone-download-hls-rejected-v14.jpg | 1320x2232 | 134433 | `f1353d5d22369cd6d62f0ede11e995f38935aadb57ed7a5ba0d44163a28f7118` |
| phone-download-offline-play-v14.jpg | 1320x2232 | 101004 | `4f45fa043af9ecc966f3fc9977954dcc121f74e45bede6e91784f44f53a3a07f` |
| phone-download-paused-v14.jpg | 1320x2232 | 121087 | `e7256bbe8f17c1f41b8b61af5139c606e0dd5296fd31e060d722bd62f7b71809` |
| phone-download-restart-v14.jpg | 1320x2232 | 122215 | `a03b5b406b0e09ec95694cee769c06a54477e2d0a87809dfcbd619d9ef0f94d2` |
| phone-download-resumed-v14.jpg | 1320x2232 | 119503 | `a003a07f337ad74cdc3c15f089cd70e328caafa11fc91bf49fd826637e188aac` |
| phone-download-url-rejected-v14.jpg | 1320x2232 | 173970 | `7a88103bf9d1c7cefc88fd2d9cfff471a930dff0e80ff2f9491acb476b391e93` |
| phone-network-download-entry-v14.jpg | 1320x2232 | 159890 | `0d7c2c671bfe1b2c144cc1c92545ef9aac436b21f2445f21d8a25a868be12873` |

Notes:

- `phone-download-cap-v14.jpg`: two downloads at 47/48% plus third `pause` queued; fixture log has two GETs 18:55:54/55, third 18:57:50 after a slot frees.
- `phone-download-paused-v14.jpg`: pause at 3%; `phone-download-resumed-v14.jpg`: resumed at 1% (32 KB); resume GET 19:05:35 is 200, not 206.
- `phone-download-404-v14.jpg` / `-404-retry-v14.jpg`: 19:09:46 404, Retry 19:10:19 second 404, card remains failed.
- `phone-download-checksum-failed-v14.jpg`: two GETs 19:11:32/33, failed/retryCount=1.
- `phone-download-url-rejected-v14.jpg`: `%74oken` rejected, no request.
