---
title: Several CPUs
description: "Run tasks on all CPUs, and spread work and connections over them."
order: 63
---

# Several CPUs

`cardio.run` and `async fn main` do everything on one thread. `cardio.run_on(workers, f(..))` runs the same program on several. Each worker is a thread with its own loop, and **a task stays on the worker it was started on**.

This counts primes on all CPUs (`examples/cpus`):

```blood
const PART: u64 = 50_000

fn is_prime(n: u64) -> bool {
    if n < 2 { return false }
    let d: u64 = 2
    while d * d <= n { if n % d == 0 { return false }; d += 1 }
    true
}

async fn part(from: u64, to: u64) -> u64 {
    let found: u64 = 0
    for n in from..to { if is_prime(n) { found += 1 } }
    found
}

/// Cuts the numbers into parts and gives them to the workers in turn.
pub async fn primes(below: u64) -> u64 fails { cardio.Cancelled } {
    let parts: Vec<cardio.Task<Part>> = []
    let from: u64 = 0
    while from < below {
        parts.push(cx.spawn_on(cx.next_worker(), part(from, std.num.min(from + PART, below))))
        from += PART
    }
    let found: u64 = 0
    for p in parts { found += await p? }
    found
}

pub fn main() needs { std.sys.Poll, std.sys.Clock, std.sys.Stdio } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    provide { std.tasks.PoolTasks } {
        let found = cardio.run_on(std.tasks.Tasks.width(), primes(10_000_000))?
        std.sys.Stdio.write_out("$found primes\n")?
    }
}
```

The threads come from Blood's `std.tasks.PoolTasks`, which your `main` provides, so write it as a plain `fn main`. `Tasks.width()` is the number of CPUs. `run_on` never uses more workers than that, so ask `cx.workers()` how many there are.

## Spread the work

`cx.spawn` starts a task on the worker that calls it. That is the cheapest, and tasks that talk to each other a lot are best kept together. To use other CPUs, say so:

| Write | What happens |
|---|---|
| `cx.spawn_on(worker, f(..))` | Starts the task on that worker, from 0 to `cx.workers() - 1` |
| `cx.next_worker()` | Names the workers in turn |
| `cx.worker()` | The worker that runs this task |

The example cuts the numbers into parts and gives them out in turn.

All of this also works in a plain `run`, which has one worker.

## What works between workers

- **Tasks.** Await or cancel a task on any worker.
- **Channels.** Senders and receivers can be on any worker. A message to another worker may have to wake its thread, which takes far longer than one that stays: about 16 µs instead of 0.2 µs when both sides only wait for each other.
- **`cx.wake(id)` and `cx.cancel(id)`**, with the ID of a task on any worker. A cancelled task on another worker may run a little longer before it hears of it.
- **The end.** When the first task ends, the tasks of all workers are cancelled, and `run_on` returns once every `defer` has run. It fails with [`Stuck`](tasks.md#stuck) only when no worker can go on.

Open sockets stay on their worker, see below.

## Connections

A `Conn` or `Listener` works only on the worker that opened it. Using or closing it on another one traps with `socket_is_of_this_worker`. To move a connection, detach it here and attach it there. The echo server on the page about [Network](network.md#an-echo-server) does so with every connection it takes:

```blood
            .Ok(c) => match try c.detach(mut cx) {
                .Ok(loose) => cx.spawn_on(cx.next_worker(), talk(move loose))
                .Err(_) => () // it broke already
            }
```

`c.detach(mut cx)` gives a `LooseConn`, which can go anywhere. The new task takes it over:

```blood
    let c = loose.attach(mut cx) ?? return
    defer c.close(mut cx)
```

If either of them fails, the connection is closed. A `LooseConn` that you don't need any more ends with `c.close()`.

On Linux, every worker can also listen on the same port, with `cardio.listen_with` and `reuse_port: true` in its options. The system then shares out the connections. In our tests both ways were equally fast.

## What to expect

- **Workers don't take work from each other.** If one has long tasks and another none, the second stays idle. Cut long work into parts and spread them.
- **Tasks run on several threads at once.** Keep shared values in a `Shared` mutex or atomic, or send them through a channel. What a task gets and gives back must be `std.Portable`, which plain data and all of Cardio's types are.
- **A task that calculates still holds up the other tasks of its worker**, so [blocking calls](blocking.md) belong elsewhere here too.
- **In tests**, provide `std.tasks.Tasks.Deterministic` along with [the simulated environment](testing.md). `run_on` then uses one worker and the virtual clock. To test with real threads, provide `std.tasks.PoolTasks`, `std.sys.Poll.Live` and `std.sys.Clock.Live`.

## With step functions

`cardio.run_on(workers, first, step, cancel)` takes the same functions as `run` (`examples/steps/primes.blood`):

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

The step starts the parts and keeps a list of joins:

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

`cx.spawn_on` returns a `Handle`, which any worker may join, detach or cancel. `cx.spawn_detached_on(worker, task)` starts a task without one. Give them a task that hasn't waited yet, because a wait that has begun can't change its worker. Blood refuses closures that change a local or use something threads can't share.

`examples/steps/echo.blood` hands out its connections like this:

```blood
fn hand_out(move c: cardio.Conn, mut cx: cardio.Cx<Job, bool>) needs { std.sys.Net, std.sys.Poll } {
    let worker = cx.next_worker()
    match try c.detach(mut cx) {
        .Ok(loose) => cx.spawn_detached_on(worker, .Greet { c: move loose })
        .Err(_) => () // it broke already
    }
}
```

```blood
            .Greet { c } => match try c.attach(mut cx) {
                .Ok(c) => { now = reading(move c, std.bytes.Bytes.new()) }
                .Err(_) => { return .Done(true) }
            }
```

Next: [Cardio in a library](libraries.md)
