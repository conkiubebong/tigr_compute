# tigr_compute

## Package install

```sh
daomai install tigr_tensor-0.1.1 tigr_compute-0.1.1
```

Use DaoMai 0.2.41 for the verified source and native x64 smoke checks.

Backend capability, execution plans, a CPU scalar reference backend and dispatch for the
TANN contract v1 (`TigrAI/contracts/v1/tensor-backend.md` §5, `capability.md`,
`common.md` §3), built on `tigr_tensor`.

- `ExecutionPlan`: a bounded DAG of tensor ops (`add`, `mul`, `sum`, `dot`, `full`/fill,
  `store`/copy) over symbolic values. It is acyclic by construction, and `PlanLimits`
  (`max_ops`, `max_depth`, `max_concurrency`) is checked before a node is added.
- `CpuReferenceBackend` (`cpu-scalar-ref`): runs a sealed plan synchronously on one thread
  through tigr_tensor's scalar kernels. Temps are freed after their last use, and bindings
  are borrowed as views inside a job `Arena`. Pass `cancelled=True` as the fourth
  argument to `submit()` to reject a request before taking bindings or issuing a fence.
  Once execution starts it runs on the calling thread. A `TensorError` releases the
  job arena and retires its fence before it reaches the caller. Earlier output writes
  remain visible if a later op fails.
- `Fence`: a completion fence. The CPU backend is synchronous, so a fence is already
  signaled when `submit()` returns. There is no asynchronous execution.
- `BackendDesc` / `Claim` / `Measurement`: `probe()` runs every op on hand-derived vectors.
  A claim is `VERIFIED` only when the probe passed **and** the caller supplies the SHA-256
  of the exact native binary that is running, plus the compiler commit. Otherwise the
  claim is `NOT_PROBED`. `inference`/`backward` are `NOT_PROBED` (no model parity yet), and
  `bulk_float_io` is `scalar_loop`.
- `Dispatcher`: selects a backend from claims. Only `cpu-scalar-ref` has an executor. A
  GPU/NPU descriptor can be registered, but dispatching to it raises
  `UNSUPPORTED/backend.no_executor`.

- `matmul_tiled`: tiled scalar matmul over tigr_tensor's public `dot` and views.
- `probe_npu` and `probe_vulkan_instance`: capability probes only. NPU is reported as
  unsupported, and no compute work is dispatched to Vulkan.

This package implements no GPU, NPU, SIMD or bulk-float acceleration and claims none.
Dependency direction: `compute → tensor` only. `tigr_tensor` never imports `compute`.
No type in this package or its imports defines a finalizer.

Import name: `compute`.

## Example

```tigr
from tensor import TensorDesc, tensor_empty, from_list_f, to_list_f
from compute import ExecutionPlan, PlanLimits, CpuReferenceBackend, ExecResult


def shape(n: int) -> list[int]:
    s: list[int] = []
    s.append(n)
    return s


def main() -> None:
    p: ExecutionPlan = ExecutionPlan("plan.demo", PlanLimits())
    a: int = p.declare_input("f64", shape(4))
    b: int = p.declare_input("f64", shape(4))
    c: int = p.declare_input("f64", shape(4))
    o: int = p.declare_output("f64", shape(4))
    t: int = p.add(a, b)
    u: int = p.mul(t, c)
    p.store(u, o)
    p.sum(u)
    p.seal()
    ins: list[TensorDesc] = []
    outs: list[TensorDesc] = []
    for i in range(3):
        ins.append(tensor_empty("f64", shape(4), "job.demo"))
    outs.append(tensor_empty("f64", shape(4), "job.demo"))
    va: list[float] = [1.0, 2.0, 3.0, 4.0]
    vb: list[float] = [0.5, 0.5, 0.5, 0.5]
    vc: list[float] = [2.0, -1.0, 0.5, 4.0]
    from_list_f(ins[0], va)
    from_list_f(ins[1], vb)
    from_list_f(ins[2], vc)
    be: CpuReferenceBackend = CpuReferenceBackend()
    r: ExecResult = be.submit(p, ins, outs)
    print(r.status, r.scalars[0])        # COMPLETED 20.25  ((a+b)*c = [3, -2.5, 1.75, 18])
    for x in ins:
        x.close()
    for y in outs:
        y.close()


main()
```

For local testing, use `tigr_tensor` v0.1.1.
Run the interpreter, strict Windows native and leak gates with the compiler checkout
that matches the installed DaoMai:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 -RuntimeRoot ../Tigr/compiler
```

The runner also builds the Android ARM64 and ARMv7 test executables. Those gates
are build-only until the binaries are executed on devices. On Linux the same
runner builds and executes the linux-x64 binaries. A native Linux binary's `sys.argv` omits
the program name, so the test programs read their arguments from the end. The heap-block leak gate needs
`--mem-stats`, which linux-x64 binaries do not implement, so it runs on Windows only; on Linux
the leak driver still has to exit cleanly with no open buffer, tensor or fence.

## DaoMai 0.2.36 `--strict` constraints this code works around

1. A class with 9 or more fields leaks the whole instance in native builds when one
   field is `list[float]`, `list[str]`, `list[bool]` or a class. Classes here stay at 8
   fields or fewer, or use `int`/`str`/`list[int]`/`list[Class]` fields only.
2. A temporary class instance passed to an ordinary (non-`__init__`) parameter is never
   dropped. Bind it to a local first.
3. `try` cannot appear in a function that owns values bound in loops (E0390). Guarded
   code lives in helpers whose parameters are all borrowed.

See `TigrClusterAI/work/discovery/F02-compute.md` for repros.
