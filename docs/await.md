---
title: "Writing tasks with await"
label: "await"
description: "async functions for Blood: write async fn, spawn and await, and let cardio-await write the rest."
order: 15
---

# Writing tasks with await

Blood has no `async`/`await`. Cardio comes with a program that adds them, `cardio-await`. You write `async fn`s, start them with `cx.spawn` and wait with `await`:

```blood
namespace greet

async fn hello(name: str) -> str needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(50))
    "hello, $name"
}

async fn main() needs { std.sys.Stdio } fails { cardio.Cancelled, std.sys.IoError } {
    let a = cx.spawn(hello("blood"))
    let b = cx.spawn(hello("cardio"))
    std.sys.Stdio.write_out("${await a?}, ${await b?}\n")?
}
```

It turns each `async fn` into a step function, and writes the enum of all tasks, its `step` and `cancel`, and the real `main`. You never write those yourself. The result is plain Blood that you can read.

## Get it

It comes with Cardio: [one command](start.md#get-cardio-await) after `blood pkg add` installs it, and each project uses the translator of its own Cardio version. CI needs the same command.

## Use it

Write the code in files that end in `.ablood`, and put `cardio-await` where you would write `blood`:

```sh
cardio-await run greet.main
cardio-await test
cardio-await build --release greet.main
```

Each translates every `.ablood` file of the project and then calls `blood` with the same words. `main.ablood` becomes `main.blood` beside it. Commit both or ignore the second in Git, but change only the first. `cardio-await` alone only translates, and `cardio-await --check` fails when a translation is old: use it in CI.

It only replaces files it wrote itself, which start with `// Written by cardio_await`. If you already have a `main.blood` of your own beside `main.ablood`, it stops, names the file and changes nothing.

An `.ablood` file can hold any other Blood code too, such as types, plain functions and tests.

## Starting tasks

| Write | What it does |
|---|---|
| `await echo(..)` | Runs `echo` as part of this task |
| `let h = cx.spawn(echo(..))` | Starts a task and keeps it as a `cardio.Task<Echo>` |
| `await h` | Waits for its result. It fails as `echo` does, or with `cardio.Cancelled` |
| `cx.spawn(echo(..))` as a line of its own | Starts a task whose result nobody wants |
| `cx.spawn_on(worker, echo(..))` | The same on another [worker](workers.md) |
| `h.cancel(mut cx)` | Cancels the task |

A `cardio.Task` is named after its function: `cardio.Task<FindUser>` for `find_user`. You need the name for a list or a parameter:

```blood
async fn sum(n: u64) -> u64 fails { program.lib.Lost, cardio.Cancelled } {
    let hs: Vec<cardio.Task<program.lib.Slow>> = []
    for i in 0..n { hs.push(cx.spawn_on(cx.next_worker(), program.lib.slow(i))) }
    let all: u64 = 0
    for h in hs { all += await h? }
    move all
}
```

You may drop a `cardio.Task`. The task then runs on. It belongs to the one that started it: only that one can await it, and when that one is cancelled, the tasks it never awaited are cancelled too.

The result of a task you keep in a `let` stays in memory until you await it or the task that started it ends. In a loop that runs for long, such as one that accepts connections, start tasks you don't await with `cx.spawn(..)` on a line of its own, or with `let _ = cx.spawn(..)`. Those leave nothing behind.

`async fn main` runs on one CPU. For more, start the loop yourself in a plain `main`: `provide { std.tasks.PoolTasks } { cardio.run_on(8, serve())? }`. `cardio.run(serve())` does the same on one, also in tests:

```blood
test "it greets" {
    provide { std.sim.SimTapeStore, std.sim.SimClockStore, std.sim.SimNetStore, std.sim.NetEnv, std.sys.Stdio.Null } {
        assert cardio.run(hello("you"))? == "hello, you"
    }
}
```

All tasks of a program share one enum, so a test, and a `main` that calls `run`, need the services of all of them. That is why this test provides `Stdio`.

## A server

This is `examples/await`:

```blood
/// Takes connections and starts a task for each.
async fn main() needs { std.sys.Net, std.sys.Poll, std.sys.Clock, std.sys.Stdio, std.sys.Env } fails { std.sys.IoError } {
    let args = std.os.args()
    let port = if args.len() > 0 { std.num.parse_u64(args[0]) ?? 7979 } else { 7979 }
    let l = cardio.listen(std.sys.SocketAddr.localhost(port.to_u16()), mut cx)?
    defer l.close(mut cx)
    std.sys.Stdio.write_out("echo on 127.0.0.1:$port\n")?
    loop {
        match await cardio.accept(l) {
            .Ok(c) => cx.spawn(echo(move c))
            // Too many files are open, for example.
            .Err(_) => await cardio.sleep(std.time.millis(100))
        }
    }
}

/// Sends back whatever it gets, until the client stops or is silent for a minute.
async fn echo(c: cardio.Conn) needs { std.sys.Net, std.sys.Clock } {
    defer c.close(mut cx)
    let buf: std.bytes.Bytes = std.bytes.Bytes.new()
    loop {
        let got = await cardio.timeout(std.time.seconds(60), cardio.read(c, move buf, 4096)) ?? return
        if got.n == 0 { return }
        buf = await cardio.write(c, move got.buf) ?? return
    }
}
```

## What you can write

- `await` works on `async fn`s, on started tasks, on Cardio's waits, and on [waits of your own](waiting.md#an-operation-of-your-own).
- It can stand nearly anywhere in an expression, also in conditions, `match` guards and `for`. `&&`, `||` and `??` skip it as they skip other calls.
- `cx` is always there: `cx.spawn(..)`, `c.close(mut cx)`.
- `timeout`, `any`, `all`, `any_of` and `all_of` take waits and started tasks: `await cardio.any(ask("a"), ask("b"))?`.
- `defer` runs when its block ends, and also when the task is cancelled.

A wait that can fail is written in one of three ways:

| Write | When it fails |
|---|---|
| `await f(..)?` | The function fails too |
| `await f(..) ?? value` | It goes on with `value`; `return`, `break` or a block work too |
| `match await f(..) { .Ok(v) => .., .Err(e) => .. }` | It goes on in `.Err`. Only for a wait that fails in one way: `timeout` adds `TimedOut` to those of the wait inside, and a started task adds `Cancelled` |

## State that many tasks share

An `async fn` owns its parameters, so it can't borrow a database or a cache. Give each task its own handle with `share()`, and `release()` it in a `defer`:

```blood
/// Each task holds its own handle of the names.
async fn pick_name(names: std.sync.Shared<Names>, n: u64) -> str needs { std.sys.Clock } {
    defer names.release()
    await cardio.sleep(std.time.millis(1))
    names.with({ s => s.all[n].clone() })
}
async fn pick_two() -> str fails { cardio.Cancelled } {
    let names: std.sync.Shared<Names> = std.sync.Shared.new(Names { all: ["ann", "bo"] })
    defer names.release()
    let a = cx.spawn(pick_name(names.share(), 0))
    let b = cx.spawn(pick_name(names.share(), 1))
    "${await a?} ${await b?}"
}
```

## In a library

An `async fn` that starts no tasks works in every program. A library can publish it: commit the translated file, and the program's own `cardio-await` finds it if both are in one workspace.

A library that runs waits its users write, such as a web framework and its pages, needs one type for them. `async enum` makes it from functions that give the same type:

```blood
pub async enum Work {
    slow // may fail
    fast
}
```

`slow_work(slow(1))` makes a `Work`. It is a wait like any other, with `work_step` and `work_cancel` for code that takes those as functions.

If one of the functions can fail, so can the whole `Work`. A library that expects waits that can't fail, such as a page that always gives an answer, is then refused by Blood at the place where the program hands it `work_step`. So let the functions of such an enum handle their own failures, with `??` or `match`.

## Limits

The translator refuses what it knows it can't do and names the line. These come up most:

| It can't | Write instead |
|---|---|
| Work out every type | A type on the `let`, when the value is used after a later wait: `let name: Type = ..` |
| Keep a borrowed value across a wait | `match move value`, or a clone |
| Wait inside a closure | A `for` loop |
| Start something other than a call of an `async fn` or a wait | An `async fn` around it |
| Give a task's result back when it is `linear`, such as a connection | A [channel](channels.md) |
| `for` over a list of `linear` values | `while (try list.pop()) is .Ok(x) { .. }`, with `defer for x in move list { .. }` above it |
| `await f(..) catch { .. }` | `match await f(..)` |
| Give a name to a second value inside a block, when the block waits | Another name |
| `errdefer`, and a `defer {` over several lines | `defer` on one line, or a call to a function that does it all |
| `"""` strings inside an `async fn` | A `const` |
| Type parameters: `async fn f<T>(..)`, `await f<T>(..)` | A function for each type |
| `await cardio.blocking(..)`, whose step takes the work as a function | [A wait of your own](waiting.md#an-operation-of-your-own) around it |

- A connection, listener or channel handle needs a `defer` that closes it if it is held across a wait. Without one, Blood refuses the translated code.
- It doesn't check your program: Blood does, when it compiles the `.blood` file. `cardio-await check`, `run`, `build`, `test` and `lint` show its errors with the place in your `.ablood` file. If you call `blood` yourself, they point at the `.blood` file, where a comment says from which line each function comes. Now and then Blood refuses code that would be fine without the `await`. A simpler line, such as a `let` for the result, solves that.
- The whole header of an `async fn` has to be on one line.

## Mixing with tasks written by hand

To use `async fn`s in a program that has its own enum, `step` and `cancel`, write what the tasks are above the first one: `tasks Job -> bool` stands for `cardio.Cx<Job, bool>`. The translator then writes only the functions: `async fn echo(..)` becomes `echo`, `echo_step` and `echo_cancel`, with the state `Echo`. `cx.spawn` takes a `Job`, as in the other pages. Every `.ablood` file of the program needs that line.

You can also name files, and only those are translated: `cardio-await handlers.ablood users.ablood waits.blood`. Of a `.blood` file it reads the headers.

Next: [Tasks](tasks.md)
