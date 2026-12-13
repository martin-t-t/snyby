# dtorrent_task_v2 0.5.4, patched for SnyBy

This is dtorrent_task_v2 0.5.4 from pub.dev (https://github.com/atlet99/dtorrent_task_v2). It is BSD 3-Clause; see LICENSE, which is kept as is. Only `lib/`, `LICENSE`, `pubspec.yaml` and `CHANGELOG.md` are copied. SnyBy uses it through `dependency_overrides` in its pubspec.yaml.

Every change is marked `SnyBy patch` in the code:

1. `lib/src/lsd/lsd.dart`:
   - A send that returns 0 is now retried 5 times, 200 ms apart, and then given up. The original retried with `Timer.run` forever. On iOS, which refuses multicast without a special entitlement, that spun without end, and `TorrentTask.start()`, which awaits LSD, never returned.
   - A closed socket stops the sends.
   - `LSD.debugSend` lets tests stand in for the socket.
2. `lib/src/task.dart`:
   - `TorrentTask.localNetworkDiscovery` (false on iOS) skips LSD and UPnP/NAT-PMP port mapping.
   - `start()` waits at most `TorrentTask.startStepTimeout` (10 s) for LSD and for the DHT bootstrap.
   - An LSD failure no longer fails `start()`.
3. `lib/src/torrent/torrent_parser.dart`: `_extractInfoDictBytes` now walks the bencode. The original counted every `d`/`e` byte, so every torrent got a wrong info hash.
4. `lib/src/standalone/dht/standalone_dht.dart`:
   - DHT answers are recognised. `y` decodes to bytes, so the original `message['y'] != 'r'` dropped them all.
   - Queries are sent with byte strings. The transaction id, node id, info hash and token were `List<int>`, which bencode writes as lists of integers, so no node could answer.
