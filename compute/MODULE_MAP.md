# tigr_compute module map

| Source | Responsibility |
| --- | --- |
| `__init__.tg` | Public entry point |
| `_claim.tg` | `Claim`, `Measurement`, `ProbeEvidence`, `validate_claim` (common.md §3 hygiene), `claim_from_probe`, JSON string writer |
| `_backend.tg` | `BackendDesc` (+ `BackendClaims`, `BackendInfo`), `DTypeSupport`, `OpSupport`, `to_json`, `contract_dispatchable` (tensor-backend.md §5), `kernel_ready` |
| `_plan.tg` | `ExecutionPlan` (bounded, acyclic-by-construction op DAG), `PlanLimits`, op codes |
| `_fence.tg` | Completion fence registry and `Fence` (synchronous CPU backend: signaled at return) |
| `_cpu.tg` | `CpuReferenceBackend` (`cpu-scalar-ref`): validate, estimate, submit, probe; `ExecResult` |
| `_dispatch.tg` | `Dispatcher`: claim-based backend selection, executes only on the CPU reference |
| `_matmul.tg` | `matmul_tiled`: tiled scalar matmul built only from tigr_tensor's public `dot`/`slice_view`/`transpose_view`/`get_f`/`set_f` (B01, no new kernel, no SIMD) |
| `../tests/` | `test_compute.tg` (conformance), `test_matmul.tg` (matmul conformance), `leak_driver.tg` (leak gate), `run_tests.ps1` |

Depends on: `tensor` (tigr_tensor). Never imported by `tensor`.
