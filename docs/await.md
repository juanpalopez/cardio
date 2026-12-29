---
title: "Writing tasks with await (optional)"
label: "await (optional)"
description: "An optional translator that turns async functions into step functions."
order: 65
---

# Writing tasks with await (optional)

Blood has no `async`/`await`. Cardio comes with a small program that adds them: it reads a file with `async fn` and `await`, and writes the step functions you would otherwise write by hand. You don't need it. Everything in Cardio works without it, and the two styles mix freely.

This is the whole connection of an echo server (`examples/await`):

```blood
/// Sends back whatever it gets, until the client stops or is silent for a minute.
async fn echo(c: cardio.Conn) -> bool needs { std.sys.Net, std.sys.Clock } {
    defer c.close(mut cx)
    let buf: std.bytes.Bytes = std.bytes.Bytes.new()
    loop {
        let got = await cardio.timeout(std.time.seconds(60), cardio.read(c, move buf, 4096)) ?? return true
        if got.n == 0 { return true }
        buf = await cardio.write(c, move got.buf) ?? return true
    }
}
```

## Get the translator

It is a program in Cardio's repository. Build it from the version of Cardio that you use:

```sh
git clone --branch v0.1.0 https://github.com/juanpalopez/cardio.git
cd cardio
blood build --release cardio_await.main -o ~/.local/bin/cardio-await
```

## Use it

1. Write the functions in a file that ends in `.ablood`. Above the first one, say what the program's tasks are: `tasks Job -> bool` stands for `cardio.Cx<Job, bool>`.
2. Run `cardio-await handlers.ablood`. It writes `handlers.blood` beside it. Commit both, and change only the first.
3. Use the result like a wait of your own. `async fn echo(..)` becomes `echo`, `echo_step` and `echo_cancel`, with the state `Echo`:

```blood
/// Every kind of task in this program.
pub linear enum Job {
    Serve { w: Serve }
    Echo { w: Echo }
}

fn step(move job: Job, mut cx: cardio.Cx<Job, bool>) -> cardio.Step<Job, bool> needs { std.sys.Net, std.sys.Poll, std.sys.Clock } {
    match move job {
        .Serve { w } => match move serve_step(move w, mut cx) { .Wait(w) => .Wait(.Serve { w: move w }), .Done(ok) => .Done(ok) }
        .Echo { w } => match move echo_step(move w, mut cx) { .Wait(w) => .Wait(.Echo { w: move w }), .Done(ok) => .Done(ok) }
    }
}

fn cancel(move job: Job, mut cx: cardio.Cx<Job, bool>) needs { std.sys.Net } {
    match move job {
        .Serve { w } => serve_cancel(move w, mut cx)
        .Echo { w } => echo_cancel(move w, mut cx)
    }
}
```

Name every file that has functions you `await`: `cardio-await handlers.ablood users.ablood waits.blood`. It translates the `.ablood` files and only reads the headers of the others. `cardio-await --check` with the same files writes nothing, and fails when a translation is old: use it in CI.

## What you can write

- `await` works on `async fn`s, on Cardio's waits, and on [waits of your own](waiting.md#an-operation-of-your-own).
- It can stand nearly anywhere in an expression, also in conditions, `match` guards and `for`. `&&`, `||` and `??` skip it as they skip other calls.
- `cx` is always there: `cx.spawn(..)`, `c.close(mut cx)`.
- `timeout`, `any`, `all`, `any_of` and `all_of` take waits, without their `_step` and `_cancel` functions: `await cardio.any(ask("a"), ask("b"))?`.
- `defer` runs when its block ends, and also when the task is cancelled.

A wait that can fail is written in one of three ways:

| Write | When it fails |
|---|---|
| `await f(..)?` | The function fails too |
| `await f(..) ?? value` | It goes on with `value`; `return`, `break` or a block work too |
| `match await f(..) { .Ok(v) => .., .Err(e) => .. }` | It goes on in `.Err`. Only for a wait that fails in one way: `timeout` adds `TimedOut` to those of the wait inside |

## Limits

The translator refuses what it knows it can't do and names the line. These come up most:

| It can't | Write instead |
|---|---|
| Work out every type | A type on the `let`, when the value is used after a later wait: `let name: Type = ..` |
| Keep a borrowed value across a wait | `match move value`, or a clone |
| Wait inside a closure | A `for` loop |
| `for` over a list of `linear` values | `while (try list.pop()) is .Ok(x) { .. }`, with `defer for x in move list { .. }` above it |
| `await f(..) catch { .. }` | `match await f(..)` |
| Give a name to a second value inside a block, when the block waits | Another name |
| `errdefer`, and a `defer {` over several lines | `defer` on one line, or a call to a function that does it all |
| `"""` strings inside an `async fn` | A `const` |
| Type parameters: `async fn f<T>(..)`, `await f<T>(..)` | A function for each type |
| `await cardio.blocking(..)`, whose step takes the work as a function | [A wait of your own](waiting.md#an-operation-of-your-own) around it |

- A `linear` value, such as a connection or a handle, needs a `defer` that gives it back if it is held across a wait. Without one, Blood refuses the translated code.
- It doesn't check your program: Blood does, when it compiles the `.blood` file, and its errors point there. A comment in that file says from which line each function comes. Now and then Blood refuses code that would be fine without the `await`. A simpler line, such as a `let` for the result, solves that.
- The whole header of an `async fn` has to be on one line.

Next: [Testing](testing.md)
