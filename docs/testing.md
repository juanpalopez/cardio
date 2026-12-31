---
title: Testing
description: "Tests in which sleeping takes no time."
order: 70
---

# Testing

Blood's simulated environment has a virtual clock. When all tasks wait, it jumps to the next timer, so a test of an hour's sleep ends at once and always sees the same times.

This tests the program from [Getting started](start.md). Put it in a file whose name ends in `_tests.ablood`, beside the program, and run `blood run async.blood -- test`:

```blood
namespace greet

test "it greets" {
    provide { std.sim.SimTapeStore, std.sim.SimClockStore, std.sim.SimNetStore, std.sim.NetEnv, std.sys.Stdio.Null } {
        assert cardio.run(hello("you"))? == "hello, you"
    }
}
```

`cardio.run(f(..))` runs any `async fn` of the program and gives its result.

The four names after `provide` replace the clock and the network. A test of your own needs them too, and all other services that the tasks of your program use, such as `Stdio` here: they share one enum, so `run` asks for the services of all.

- **Time moves only while every task waits**, or when a task calls `std.sys.Clock.sleep`. A task that is always ready again therefore keeps the clock still, and a test that waits for a timer never ends. `blood test --timeout 20` stops it.
- **Sockets work too.** `cardio.listen` and `cardio.connect` then use a network in memory, on which data arrives at once. To make it slow, let it hand out data in pieces or break connections, call `std.sim.NetCtrl.set_faults`. [`src/net_tests.blood`](https://github.com/juanpalopez/cardio/blob/main/src/net_tests.blood) has examples.
- **Threads are real, also in a test.** The virtual clock doesn't wait for them, so timers may go off while [blocking work](blocking.md) runs. Add `std.sys.Threads.Denied` to the names after `provide`, and the task does the work itself. Work that has to wait for a [channel](channels.md#other-threads) traps then, so test it with real threads. Either way, Blood refuses work that uses the virtual clock, the simulated network or `std.sys.MemFs`; for tests with a real thread, provide `std.sys.Poll.Live`, `std.sys.Clock.Live` and `std.sys.Threads.Live`.
- **Programs that use [several CPUs](workers.md#what-to-expect)** run on one worker here. Add `std.tasks.Tasks.Deterministic` to the names after `provide`.
- **To see the order of things**, let the tasks write to a shared log and compare it at the end. [`src/cardio_tests.blood`](https://github.com/juanpalopez/cardio/blob/main/src/cardio_tests.blood) does this throughout.
- **An `async fn` that is started as a task** must be in a file of the program, not in the test file.
- **Test the cancel paths too.** The compiler checks that nothing is forgotten, not that the right thing happens.

## With step functions

Give `run` the `step` and `cancel` of the program. This tests the one from [Step functions](steps.md), in a file whose name ends in `_tests.blood`:

```blood
namespace app.tests

test "the greeting takes 50 ms, but only on the virtual clock" {
    provide { std.sim.SimTapeStore, std.sim.SimClockStore, std.sim.SimNetStore, std.sim.NetEnv } {
        let begun = std.sys.Clock.now()
        let text = cardio.run(
            app.Job.Main { wait: .None },
            { move j, mut cx => app.step(move j, mut cx) },
            { move j, mut cx => app.cancel(move j, mut cx) },
        )?
        assert text == "hello, blood"
        assert std.sys.Clock.now() - begun == 50_000_000
    }
}
```

Next: [Coming from Tokio](tokio.md)
