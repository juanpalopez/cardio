---
title: Several CPUs
description: "Run tasks on all CPUs, and spread work and connections over them."
order: 63
---

# Several CPUs

`cardio.run` does everything on one thread. `cardio.run_on(workers, first, step, cancel)` runs the same program on several. Each worker is a thread with its own loop, and **a task stays on the worker it was started on**.

This counts primes on all CPUs (`examples/docs/primes.blood`):

```blood
fn count(below: u64) -> u64 needs { std.sys.Poll, std.sys.Clock, std.tasks.Tasks } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    cardio.run_on(
        std.tasks.Tasks.width(),
        Job.Start { below },
        { move j, mut cx => step(move j, mut cx) },
        { move j, mut cx => cancel(move j, mut cx) },
    )?
}

pub fn main() needs { std.sys.Poll, std.sys.Clock, std.sys.Stdio } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    provide { std.tasks.PoolTasks } {
        let found = count(10_000_000)?
        std.sys.Stdio.write_out("$found primes\n")?
    }
}
```

The threads come from Blood's `std.tasks.PoolTasks`, which your `main` provides. `Tasks.width()` is the number of CPUs. `run_on` never uses more workers than that, so ask `cx.workers()` how many there are.

## Spread the work

`cx.spawn` starts a task on the worker that calls it. That is the cheapest, and tasks that talk to each other a lot are best kept together. To use other CPUs, say so:

| Write | What happens |
|---|---|
| `cx.spawn_on(worker, task)` | Starts the task on that worker, from 0 to `cx.workers() - 1`, and returns a `Handle` |
| `cx.spawn_detached_on(worker, task)` | The same without a handle |
| `cx.next_worker()` | Names the workers in turn |
| `cx.worker()` | The worker that runs this step |

The example cuts the numbers into parts and gives them out in turn:

```blood
        .Start { below } => {
            let waits = Vec.new_linear<cardio.Join>()
            let from: u64 = 0
            while from < below {
                let worker = cx.next_worker()
                waits.push_linear(cardio.join(cx.spawn_on(worker, .Part { from, to: std.num.min(from + PART, below) })))
                from += PART
            }
            add(Adding { waits: move waits, sum: 0 }, mut cx)
        }
```

All of this also works in a plain `run`, which has one worker.

## What works between workers

- **Handles.** Join, detach or cancel a task from any worker. A handle may also be given to a task elsewhere.
- **Channels.** Senders and receivers can be on any worker. A message to another worker may have to wake its thread, which takes far longer than one that stays: about 16 µs instead of 0.2 µs when both sides only wait for each other.
- **`cx.wake(id)` and `cx.cancel(id)`**, with the ID of a task on any worker. A cancelled task on another worker may take a few more steps before it hears of it.
- **The end.** When the first task ends, the tasks of all workers are cancelled, and `run_on` returns once every `cancel` has run. It fails with [`Stuck`](tasks.md#stuck) only when no worker can go on.

What stays on its worker are waits that have begun, and open sockets. So give `spawn_on` a task that hasn't waited yet.

## Connections

A `Conn` or `Listener` works only on the worker that opened it. Using or closing it on another one traps with `socket_is_of_this_worker`. To move a connection, detach it here and attach it there. `examples/echo` does so with every connection it takes:

```blood
fn hand_out(move c: cardio.Conn, mut cx: cardio.Cx<Job, bool>) needs { std.sys.Net, std.sys.Poll } {
    let worker = cx.next_worker()
    match try c.detach(mut cx) {
        .Ok(loose) => cx.spawn_detached_on(worker, .Greet { c: move loose })
        .Err(_) => () // it broke already
    }
}
```

`c.detach(mut cx)` gives a `LooseConn`, which can go anywhere. The new task takes it over:

```blood
            .Greet { c } => match try c.attach(mut cx) {
                .Ok(c) => { now = reading(move c, std.bytes.Bytes.new()) }
                .Err(_) => { return .Done(true) }
            }
```

If either of them fails, the connection is closed. A `LooseConn` that you don't need any more ends with `c.close()`.

On Linux, every worker can also listen on the same port, with `cardio.listen_with` and `reuse_port: true` in its options. The system then shares out the connections. In our tests both ways were equally fast.

## What to expect

- **Workers don't take work from each other.** If one has long tasks and another none, the second stays idle. Cut long work into parts and spread them.
- **`step` and `cancel` run on several threads at once.** Blood refuses closures that change a local or use something threads can't share. Keep shared values in a `Shared` mutex or atomic, or send them through a channel. Tasks and results must be `std.Portable`, which plain data and all of Cardio's types are.
- **A step still holds up the other tasks of its worker**, so [blocking calls](blocking.md) belong elsewhere here too.
- **In tests**, provide `std.tasks.Tasks.Deterministic` along with [the simulated environment](testing.md). `run_on` then uses one worker and the virtual clock. To test with real threads, provide `std.tasks.PoolTasks`, `std.sys.Poll.Live` and `std.sys.Clock.Live`.

Next: [Cardio in a library](libraries.md)
