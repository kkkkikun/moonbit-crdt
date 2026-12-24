# python3 tools/joint_summary.py evidence/g05/ci.json evidence/g05/medium.json --by-nodes

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ci.json 3 replicas | 6 (0 failed) | 3,483 | 0.9 | 0.247 | 10.6 | 3.2 | 265 | 168 / 184 | 24 | 66 / 31 | 82 / 36 | 18 | 26 (2) | 22 (0) | 36 (+6) | 153 (41) | 0 (0) | 265 | 51 / 26 | 39 | 10 | 36 | 34 | 34 | 67 | 0.4 | 0.09 | 0.02 |
| ci.json 5 replicas | 4 (0 failed) | 3,258 | 0.5 | 0.147 | 10.6 | 2.6 | 232 | 224 / 318 | 5 | 46 / 34 | 52 / 35 | 10 | 17 (1) | 12 (1) | 29 (+4) | 103 (27) | 0 (0) | 102 | 36 / 26 | 41 | 7 | 19 | 22 | 22 | 44 | 0.7 | 0.07 | 0.01 |
| ci.json 10 replicas | 2 (0 failed) | 4,102 | 1.2 | 0.291 | 10.6 | 3.1 | 144 | 323 / 711 | 5 | 39 / 21 | 32 / 19 | 6 | 7 (0) | 5 (0) | 12 (+2) | 55 (8) | 0 (0) | 33 | 5 / 7 | 35 | 4 | 16 | 18 | 18 | 50 | 1.1 | 0.14 | 0.00 |
| medium.json 3 replicas | 8 (0 failed) | 41,539 | 18.9 | 0.454 | 12.9 | 160.4 | 3,001 | 2,008 / 1,154 | 618 | 614 / 360 | 1,208 / 693 | 236 | 330 (266) | 177 (57) | 563 (+8) | 1,925 (649) | 0 (0) | 25,407 | 574 / 395 | 435 | 39 | 59 | 303 | 303 | 350 | 38.6 | 0.72 | 1.34 |
| medium.json 5 replicas | 8 (0 failed) | 48,436 | 32.8 | 0.676 | 15.8 | 269.5 | 3,433 | 2,621 / 1,919 | 463 | 654 / 407 | 1,131 / 669 | 227 | 367 (243) | 158 (63) | 610 (+8) | 2,028 (656) | 0 (0) | 26,188 | 595 / 353 | 705 | 28 | 170 | 394 | 394 | 492 | 92.7 | 1.03 | 1.78 |
| medium.json 10 replicas | 8 (0 failed) | 71,350 | 75.1 | 1.053 | 19.4 | 652.7 | 3,812 | 4,110 / 4,583 | 286 | 825 / 431 | 1,113 / 713 | 206 | 356 (145) | 160 (94) | 656 (+8) | 2,072 (576) | 0 (0) | 7,047 | 582 / 405 | 1,432 | 17 | 427 | 453 | 453 | 575 | 229.8 | 1.58 | 1.85 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| ci.json 3 replicas | 1,378 / 36,658 [82] | 2,217 / 42,725 [36] | 220 / 1,021 [18] | 128 / 426 [42] | 857 / 16,013 [26] | 166 / 1,417 [22] |
| ci.json 5 replicas | 560 / 2,370 [52] | 453 / 6,310 [35] | 195 / 1,103 [10] | 118 / 371 [33] | 310 / 1,596 [17] | 72 / 208 [12] |
| ci.json 10 replicas | 407 / 967 [32] | 634 / 3,262 [19] | 4,181 / 23,149 [6] | 150 / 476 [14] | 382 / 1,092 [7] | 77 / 242 [5] |
| medium.json 3 replicas | 2,372 / 17,649 [1,208] | 2,155 / 16,932 [693] | 941 / 12,614 [236] | 1,435 / 12,451 [571] | 1,115 / 6,447 [330] | 893 / 10,299 [177] |
| medium.json 5 replicas | 2,857 / 13,209 [1,131] | 2,558 / 18,625 [669] | 1,111 / 13,626 [227] | 1,616 / 11,484 [618] | 1,311 / 7,620 [367] | 1,098 / 3,924 [158] |
| medium.json 10 replicas | 2,931 / 22,350 [1,113] | 2,651 / 11,164 [713] | 1,009 / 4,105 [206] | 1,844 / 11,084 [664] | 1,385 / 13,949 [356] | 1,168 / 4,465 [160] |

# python3 tools/joint_summary.py evidence/g05/long_n3.json evidence/g05/long_n5.json evidence/g05/long_n10.json

Joint-fault layer measurements

| file | cases | steps | engine s | engine ms/step | engine peak MB | model+gen s | exchanges | fallback / incremental | regressed applies | lost / dup | restarts / crashes | rollbacks | saves (dropped) | backups (dropped) | imports (+device) | compactions (cert. refused) | campaigns (devices compacted) | tombstones reclaimed | trims / forgets | offline periods | convergence phases | max history / node | final tombstones / node | peak tombstones (any node) | peak cards (any node) | snapshot MB | reply MB | backup MB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| long_n3.json all | 1 (0 failed) | 160,876 | 126.2 | 0.784 | 51.4 | 1,132.4 | 11,742 | 7,645 / 3,837 | 2,611 | 2,087 / 1,339 | 4,398 / 2,589 | 946 | 1,139 (1,132) | 623 (184) | 2,146 (+1) | 9,671 (2,650) | 81 (2,389) | 179,843 | 2,192 / 1,394 | 1,564 | 81 | 0 | 432 | 732 | 508 | 309.5 | 3.27 | 11.20 |
| long_n5.json all | 1 (0 failed) | 72,829 | 83.1 | 1.142 | 35.7 | 751.5 | 4,867 | 3,596 / 2,021 | 962 | 997 / 546 | 1,729 / 1,043 | 353 | 516 (502) | 222 (84) | 871 (+1) | 3,899 (1,058) | 33 (1,036) | 403,249 | 840 / 564 | 1,061 | 33 | 0 | 37 | 1,075 | 804 | 234.7 | 1.51 | 4.46 |
| long_n10.json all | 1 (0 failed) | 60,661 | 310.9 | 5.126 | 57.0 | 3,306.4 | 3,146 | 3,320 / 2,541 | 564 | 598 / 350 | 865 / 506 | 231 | 234 (209) | 107 (37) | 485 (+1) | 2,133 (534) | 17 (655) | 386,753 | 424 / 330 | 1,131 | 17 | 0 | 1 | 1,779 | 1,774 | 915.3 | 1.09 | 4.88 |

Recovery time per event class (engine wall, µs): mean / longest [events]

| file | restart | crash | rollback | import | save | backup |
|---|---|---|---|---|---|---|
| long_n3.json all | 4,045 / 17,264 [4,398] | 3,830 / 15,668 [2,589] | 2,275 / 13,551 [946] | 3,103 / 13,492 [2,147] | 1,889 / 10,548 [1,139] | 1,665 / 4,087 [623] |
| long_n5.json all | 4,480 / 15,827 [1,729] | 4,415 / 14,227 [1,043] | 2,527 / 8,479 [353] | 3,864 / 12,327 [872] | 2,189 / 6,631 [516] | 1,967 / 8,201 [222] |
| long_n10.json all | 10,637 / 44,098 [865] | 11,049 / 42,680 [506] | 4,738 / 20,866 [231] | 8,296 / 35,981 [486] | 4,696 / 20,284 [234] | 4,891 / 14,574 [107] |
