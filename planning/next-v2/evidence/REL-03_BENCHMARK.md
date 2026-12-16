# REL-03 comparison

Synthetic local Mac18,1 with Apple M6, arm64 macOS 27.2.1, Xcode 27.3 and Swift 6.4.4. Baseline 10ace10, after 5a0e0ca. Times are milliseconds unless noted. Samples ran on the same Mac with other local jobs. Small-sample p95 values are descriptive. Reopen timing is repository-only.

## Release • 300 tasks / 150 sessions

Matching sorted entity payloads, ordered logical requests and cursor SHA-256 `2e1c9e5a5f5a5614c58abcf40e05aaf4479bf5864ed987f425d82b5e290b8b01`.

| Operation | Baseline median / p95 | After median / p95 |
| --- | ---: | ---: |
| make_time_solver | 10.639 / 18.921 | 4.105 / 4.989 |
| project_projection | 0.141 / 1.589 | 0.144 / 0.181 |
| reopen_sqlite | 382.354 / 414.218 | 131.850 / 154.490 |
| search_projected | 2.330 / 3.193 | 2.888 / 3.157 |
| stage_complete_ticket | 819.766 / 895.154 | 126.796 / 309.504 |
| stage_create_session | 816.395 / 845.066 | 130.596 / 383.042 |
| stage_create_ticket | 804.812 / 840.964 | 131.120 / 140.659 |
| stage_edit_ticket | 802.868 / 920.440 | 133.940 / 164.608 |
| stage_reschedule_session | 824.765 / 876.607 | 135.465 / 350.837 |
| sync_ack_receipt | 761.777 / 879.193 | 128.500 / 153.955 |
| sync_apply_ten_changes | 816.301 / 834.815 | 135.466 / 143.898 |
| sync_mark_inflight | 781.482 / 885.892 | 129.572 / 207.113 |
| sync_read_cursor | 387.191 / 442.441 | 0.289 / 0.318 |
| sync_record_attempt | 860.770 / 1032.861 | 0.291 / 0.413 |
| sync_save_cursor | 776.945 / 880.669 | 0.482 / 0.590 |
| workspace_projection | 2.567 / 8.542 | 2.355 / 2.737 |
| workspace_snapshot | 400.453 / 517.014 | 140.164 / 141.290 |

Peak RSS 19.7 → 20.9 MB. Total process wall time 48.05 → 7.72 s.

## Release • 1,000 tasks / 500 sessions

Matching sorted entity payloads, ordered logical requests and cursor SHA-256 `8d808709a93f463ce2468cb23568e6ec18d7272949a88dda438923f0dcfcf157`.

| Operation | Baseline median / p95 | After median / p95 |
| --- | ---: | ---: |
| make_time_solver | 14.529 / 19.770 | 7.377 / 12.424 |
| project_projection | 0.708 / 0.710 | 0.593 / 0.664 |
| reopen_sqlite | 1547.176 / 1947.842 | 503.001 / 795.867 |
| search_projected | 11.626 / 13.850 | 12.990 / 17.145 |
| stage_complete_ticket | 3545.451 / 5066.612 | 474.738 / 527.038 |
| stage_create_session | 3202.408 / 5135.067 | 541.153 / 631.657 |
| stage_create_ticket | 4362.390 / 9902.514 | 489.932 / 850.299 |
| stage_edit_ticket | 2890.078 / 3406.792 | 470.855 / 661.462 |
| stage_reschedule_session | 3018.817 / 4431.868 | 499.673 / 1122.187 |
| sync_ack_receipt | 2944.462 / 3151.313 | 468.670 / 829.421 |
| sync_apply_ten_changes | 3168.787 / 3323.054 | 475.252 / 826.394 |
| sync_mark_inflight | 3068.406 / 5884.476 | 545.583 / 825.302 |
| sync_read_cursor | 1680.584 / 1851.606 | 0.330 / 0.956 |
| sync_record_attempt | 2939.769 / 4107.855 | 0.734 / 1.220 |
| sync_save_cursor | 3822.363 / 5317.241 | 0.528 / 1.741 |
| workspace_projection | 7.210 / 10.094 | 8.625 / 13.537 |
| workspace_snapshot | 1455.598 / 2549.510 | 522.880 / 847.417 |

Peak RSS 29.2 → 37.1 MB. Total process wall time 129.03 → 18.55 s.

## Release • 3,000 tasks / 3,000 sessions

Matching sorted entity payloads, ordered logical requests and cursor SHA-256 `be97ff274e719111059dbd8136a4efeb22f0ea0ade08a7e5dc8255073bfe41e7`.

| Operation | Baseline median / p95 | After median / p95 |
| --- | ---: | ---: |
| make_time_solver | 18.901 / 22.254 | 10.932 / 12.763 |
| project_projection | 2.300 / 2.908 | 2.468 / 3.050 |
| reopen_sqlite | 4774.098 / 4987.620 | 1817.630 / 1845.264 |
| search_projected | 22.367 / 23.391 | 24.439 / 26.027 |
| stage_complete_ticket | 9498.977 / 10125.673 | 1831.614 / 2164.154 |
| stage_create_session | 9273.707 / 9377.489 | 1783.587 / 1806.233 |
| stage_create_ticket | 9638.007 / 9733.454 | 1715.952 / 1770.615 |
| stage_edit_ticket | 9554.396 / 10462.385 | 1884.602 / 1922.191 |
| stage_reschedule_session | 9280.096 / 9366.860 | 1865.373 / 2613.047 |
| sync_ack_receipt | 9554.097 / 12311.133 | 1694.245 / 1825.634 |
| sync_apply_ten_changes | 9904.007 / 10235.346 | 1663.686 / 1820.275 |
| sync_mark_inflight | 9222.797 / 9362.739 | 1783.328 / 1904.216 |
| sync_read_cursor | 4874.257 / 5389.912 | 0.383 / 0.465 |
| sync_record_attempt | 9514.198 / 10207.840 | 0.393 / 0.454 |
| sync_save_cursor | 9838.498 / 10387.475 | 0.551 / 0.700 |
| workspace_projection | 24.515 / 25.418 | 29.015 / 30.322 |
| workspace_snapshot | 5019.790 / 5031.806 | 1703.564 / 1843.785 |

Peak RSS 75.2 → 75.7 MB. Total process wall time 346.76 → 55.90 s.

## Release • 5,000 tasks / 5,000 sessions, single-sample smoke

Matching sorted entity payloads, ordered logical requests and cursor SHA-256 `0700a8946bde8ac1a1f378329f5e32ecc73d8447f58c86adff5f04ad450311eb`.

| Operation | Baseline median / p95 | After median / p95 |
| --- | ---: | ---: |
| make_time_solver | 28.338 / 28.338 | 21.072 / 21.072 |
| project_projection | 4.134 / 4.134 | 4.861 / 4.861 |
| reopen_sqlite | 9780.114 / 9780.114 | 3041.683 / 3041.683 |
| search_projected | 44.763 / 44.763 | 47.635 / 47.635 |
| stage_complete_ticket | 18751.684 / 18751.684 | 2752.004 / 2752.004 |
| stage_create_session | 19496.918 / 19496.918 | 2882.336 / 2882.336 |
| stage_create_ticket | 18769.792 / 18769.792 | 3525.652 / 3525.652 |
| stage_edit_ticket | 20125.663 / 20125.663 | 2981.688 / 2981.688 |
| stage_reschedule_session | 18199.795 / 18199.795 | 2778.154 / 2778.154 |
| sync_ack_receipt | 17603.554 / 17603.554 | 2591.045 / 2591.045 |
| sync_apply_ten_changes | 20357.166 / 20357.166 | 3124.046 / 3124.046 |
| sync_mark_inflight | 17207.237 / 17207.237 | 2588.207 / 2588.207 |
| sync_read_cursor | 15033.689 / 15033.689 | 0.225 / 0.225 |
| sync_record_attempt | 17749.210 / 17749.210 | 0.393 / 0.393 |
| sync_save_cursor | 22324.570 / 22324.570 | 0.408 / 0.408 |
| workspace_projection | 48.935 / 48.935 | 58.238 / 58.238 |
| workspace_snapshot | 9150.406 / 9150.406 | 3091.293 / 3091.293 |

Peak RSS 104.2 → 112.9 MB. Total process wall time 247.96 → 33.35 s.

## Debug • 300 tasks / 150 sessions

Matching sorted entity payloads, ordered logical requests and cursor SHA-256 `2620a816adff0f418f739106d085133837f20897f618aae246b309939773f82c`.

| Operation | Baseline median / p95 | After median / p95 |
| --- | ---: | ---: |
| make_time_solver | 18.372 / 22.073 | 7.406 / 8.713 |
| project_projection | 1.431 / 1.924 | 0.720 / 1.071 |
| reopen_sqlite | 508.308 / 1724.714 | 188.527 / 226.662 |
| search_projected | 4.089 / 6.489 | 4.146 / 4.619 |
| stage_complete_ticket | 1716.559 / 2052.460 | 166.065 / 516.131 |
| stage_create_session | 1771.564 / 2072.776 | 174.771 / 310.230 |
| stage_create_ticket | 1304.490 / 1790.748 | 169.396 / 193.493 |
| stage_edit_ticket | 2000.207 / 2060.680 | 156.860 / 475.260 |
| stage_reschedule_session | 1602.930 / 1762.534 | 163.117 / 357.698 |
| sync_ack_receipt | 1091.246 / 1329.584 | 217.029 / 294.082 |
| sync_apply_ten_changes | 1041.477 / 1288.330 | 161.387 / 264.238 |
| sync_mark_inflight | 1121.168 / 1864.222 | 162.535 / 326.655 |
| sync_read_cursor | 497.803 / 669.675 | 0.937 / 1.302 |
| sync_record_attempt | 1030.494 / 1127.823 | 0.519 / 1.728 |
| sync_save_cursor | 1012.684 / 2444.350 | 0.980 / 3.260 |
| workspace_projection | 4.584 / 6.508 | 5.705 / 6.106 |
| workspace_snapshot | 501.140 / 927.333 | 175.717 / 234.250 |

Peak RSS 22.0 → 23.3 MB. Total process wall time 49.16 → 7.14 s.

## Reproduction and interpretation

Use the [benchmark harness](../../../tools/benchmarks/next_repository/README.md). With fewer than 20 repetitions, p95 is the largest sample. The 5,000-ticket pair uses one observation per revision and supplies a scale check rather than a reliable tail estimate. Repeat the large pair on an idle Mac before identifying a regression from p95. The benchmark starts from disposable SQLite fixtures. Reopen and workspace load timings exclude native process launch, SwiftUI rendering, signing and authorization. Project selection, search and Make Time measure projections, the production matcher and solver. Sync measures local cursor, receipt and page application, without a live network hop.

Matched benchmark digests check decoded entity state, ordered logical requests and cursor. A separate 300-ticket, 150-session one-sample run also matched an exact queued-byte and coverage digest of c45137fb163fa79f04428e4d59912d7d99ef542eaea09262b4fe1d2918ec0794 at 10ace10 and 5628642. The storage, migration and native PostgreSQL suites supply additional transaction and wire evidence. Peak RSS is the whole benchmark process, including fixture setup. The small and medium pairs spend more memory while eliminating redundant SQLite reads and decode passes. Full state materialization and validation still scale with record count.
