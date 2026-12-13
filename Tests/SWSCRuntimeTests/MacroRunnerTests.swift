// Stage 4.4 MacroRunner: offline, on a virtual clock, through fake synthesizers.
// Never posts real CGEvents and never opens the physical controller.

import SWSCKit
import Testing

@testable import SWSCRuntime

/// A virtual-clock `MacroScheduling`: scheduled work runs synchronously inside `advance(by:)`,
/// so multi-second macro timelines execute instantly and deterministically.
@MainActor
final class ManualMacroScheduler: MacroScheduling {
    final class Work: MacroScheduledWork {
        let deadline: Duration
        let sequence: Int
        var action: (@MainActor () -> Void)?

        init(deadline: Duration, sequence: Int, action: @escaping @MainActor () -> Void) {
            self.deadline = deadline
            self.sequence = sequence
            self.action = action
        }

        func cancel() {
            action = nil
        }
    }

    private(set) var now: Duration = .zero
    /// Every delay requested, in request order.
    private(set) var requestedDelays: [Duration] = []
    private var queue: [Work] = []
    private var nextSequence = 0

    /// Work that is scheduled and not cancelled.
    var pendingCount: Int { queue.filter { $0.action != nil }.count }

    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) -> any MacroScheduledWork {
        requestedDelays.append(delay)
        let work = Work(deadline: now + delay, sequence: nextSequence, action: action)
        nextSequence += 1
        queue.append(work)
        return work
    }

    /// Moves the virtual clock forward, running due work in deadline order (including work it schedules).
    func advance(by delay: Duration) {
        let target = now + delay
        while let next =
            queue
            .filter({ $0.action != nil && $0.deadline <= target })
            .min(by: { ($0.deadline, $0.sequence) < ($1.deadline, $1.sequence) })
        {
            queue.removeAll { $0 === next }
            now = next.deadline
            let action = next.action
            next.action = nil
            action?()
        }
        queue.removeAll { $0.action == nil }
        now = target
    }

    func advance(milliseconds: Int) {
        advance(by: .milliseconds(milliseconds))
    }
}

private let keyA: UInt16 = 0x00
private let keyS: UInt16 = 0x01
private let keyD: UInt16 = 0x02
private let leftArrow: UInt16 = 0x7B

private func macro(
    _ mode: MacroPlaybackMode,
    _ policy: MacroOverlapPolicy,
    _ steps: [MacroStep]
) -> MacroDefinition {
    MacroDefinition(name: "Test", playbackMode: mode, overlapPolicy: policy, steps: steps)
}

/// A `.playOnce` / `.cancelPrevious` macro.
private func macro(_ steps: [MacroStep]) -> MacroDefinition {
    macro(.playOnce, .cancelPrevious, steps)
}

@MainActor
private func makeRunner(
    zeroDelayRepeatInterval: Duration = .milliseconds(10)
) -> (MacroRunner, FakeEventSynthesizer, ManualMacroScheduler) {
    let synthesizer = FakeEventSynthesizer()
    let scheduler = ManualMacroScheduler()
    let runner = MacroRunner(
        synthesizer: synthesizer,
        scheduler: scheduler,
        zeroDelayRepeatInterval: zeroDelayRepeatInterval
    )
    return (runner, synthesizer, scheduler)
}

@Suite("MacroRunner: steps and playback modes")
@MainActor
struct MacroRunnerPlaybackTests {
    @Test("Steps run in order with exact delays; steps before the first delay run synchronously")
    func stepOrderingAndDelays() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let source = MacroSource.button(.button1)
        let result = runner.trigger(
            macro([
                .keyDown(keyCode: keyA, modifiers: [.shift]),
                .delay(milliseconds: 50),
                .keyTap(KeyCombo(keyCode: keyS, modifiers: [.command])),
                .mouseClick(button: .left, clickCount: 2),
                .delay(milliseconds: 0),
                .keyUp(keyCode: keyA, modifiers: [.shift]),
                .delay(milliseconds: 1_500),
                .keyTap(KeyCombo(keyCode: keyD)),
            ]), source: source)

        #expect(result == .started)
        #expect(synthesizer.calls == [.keyDown(keyA, [.shift])])
        #expect(scheduler.requestedDelays == [.milliseconds(50)])

        scheduler.advance(milliseconds: 49)
        #expect(synthesizer.calls.count == 1)
        scheduler.advance(milliseconds: 1)
        #expect(
            synthesizer.calls == [
                .keyDown(keyA, [.shift]),
                .keyTap(keyS, [.command]),
                .mouseClick(.left, 2),
                .keyUp(keyA, [.shift]),
            ])
        #expect(scheduler.requestedDelays == [.milliseconds(50), .milliseconds(1_500)])
        #expect(runner.isRunning(source: source))

        scheduler.advance(milliseconds: 1_500)
        #expect(synthesizer.calls.last == .keyTap(keyD, []))
        #expect(!runner.isRunning)
        #expect(synthesizer.tracker.isIdle)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("A playOnce macro without positive delays completes inside trigger")
    func synchronousCompletion() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let result = runner.trigger(
            macro([
                .keyTap(KeyCombo(keyCode: keyA)),
                .delay(milliseconds: 0),
                .mouseClick(button: .right, clickCount: 1),
            ]), source: .button(.button2))
        #expect(result == .completed)
        #expect(synthesizer.calls == [.keyTap(keyA, []), .mouseClick(.right, 1)])
        #expect(scheduler.requestedDelays.isEmpty)
        #expect(!runner.isRunning)
    }

    @Test("repeatWhileHeld repeats until release, then stops immediately")
    func repeatWhileHeld() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let source = MacroSource.button(.button4)
        runner.trigger(
            macro(
                .repeatWhileHeld, .cancelPrevious,
                [
                    .keyTap(KeyCombo(keyCode: keyA)),
                    .delay(milliseconds: 100),
                ]), source: source)

        scheduler.advance(milliseconds: 350)
        #expect(synthesizer.calls == Array(repeating: .keyTap(keyA, []), count: 4))

        #expect(runner.release(source: source))
        #expect(!runner.isRunning)
        #expect(scheduler.pendingCount == 0)
        scheduler.advance(milliseconds: 1_000)
        #expect(synthesizer.calls.count == 4)
        #expect(!runner.release(source: source))
    }

    @Test("A repeating macro without delays waits zeroDelayRepeatInterval between iterations")
    func zeroDelayRepeatDoesNotSpin() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let source = MacroSource.button(.button5)
        runner.trigger(macro(.repeatWhileHeld, .cancelPrevious, [.keyTap(KeyCombo(keyCode: keyA))]), source: source)
        #expect(synthesizer.calls.count == 1)
        #expect(scheduler.requestedDelays == [.milliseconds(10)])

        scheduler.advance(milliseconds: 35)
        #expect(synthesizer.calls.count == 4)
        runner.release(source: source)
        scheduler.advance(milliseconds: 100)
        #expect(synthesizer.calls.count == 4)

        let clamped = MacroRunner(
            synthesizer: FakeEventSynthesizer(), scheduler: ManualMacroScheduler(),
            zeroDelayRepeatInterval: .zero)
        #expect(clamped.zeroDelayRepeatInterval == .milliseconds(1))
    }

    @Test("toggleRepeat starts on the first trigger and stops on the second, even with ignoreWhileRunning")
    func toggleRepeat() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let source = MacroSource.button(.button6)
        let toggle = macro(
            .toggleRepeat, .ignoreWhileRunning,
            [
                .keyTap(KeyCombo(keyCode: keyA)),
                .delay(milliseconds: 100),
            ])

        #expect(runner.trigger(toggle, source: source) == .started)
        #expect(!runner.release(source: source))
        scheduler.advance(milliseconds: 150)
        #expect(synthesizer.calls.count == 2)
        #expect(runner.isRunning(source: source))

        // Another control is ignored while the toggle runs.
        #expect(runner.trigger(toggle, source: .button(.button1)) == .ignored)

        #expect(runner.trigger(toggle, source: source) == .toggledOff)
        #expect(!runner.isRunning)
        scheduler.advance(milliseconds: 1_000)
        #expect(synthesizer.calls.count == 2)

        // A third trigger starts it again.
        #expect(runner.trigger(toggle, source: source) == .started)
    }

    @Test("Empty-step macros: playOnce completes, repeating modes stay active without scheduling")
    func emptyStepMacros() {
        let (runner, synthesizer, scheduler) = makeRunner()
        #expect(runner.trigger(macro(.playOnce, .cancelPrevious, []), source: .button(.button1)) == .completed)

        let held = MacroSource.button(.button2)
        #expect(runner.trigger(macro(.repeatWhileHeld, .cancelPrevious, []), source: held) == .started)
        #expect(runner.activeButtons == [.button2])
        #expect(scheduler.pendingCount == 0)
        scheduler.advance(milliseconds: 10_000)
        #expect(runner.release(source: held))

        let toggled = MacroSource.button(.button3)
        #expect(runner.trigger(macro(.toggleRepeat, .cancelPrevious, []), source: toggled) == .started)
        #expect(runner.trigger(macro(.toggleRepeat, .cancelPrevious, []), source: toggled) == .toggledOff)
        #expect(synthesizer.calls.isEmpty)
        #expect(scheduler.requestedDelays.isEmpty)
    }
}

@Suite("MacroRunner: overlap policy")
@MainActor
struct MacroRunnerOverlapTests {
    @Test("cancelPrevious releases the running macro's keys before the new macro starts")
    func cancelPrevious() {
        let (runner, synthesizer, scheduler) = makeRunner()
        runner.trigger(
            macro(
                .repeatWhileHeld, .cancelPrevious,
                [
                    .keyDown(keyCode: keyA, modifiers: [.option]),
                    .delay(milliseconds: 500),
                    .keyUp(keyCode: keyA, modifiers: [.option]),
                ]), source: .button(.button1))

        let result = runner.trigger(macro([.keyTap(KeyCombo(keyCode: keyS))]), source: .button(.button2))
        #expect(result == .completed)
        #expect(
            synthesizer.calls == [
                .keyDown(keyA, [.option]),
                .keyUp(keyA, [.option]),
                .keyTap(keyS, []),
            ])
        #expect(!runner.isRunning)
        #expect(scheduler.pendingCount == 0)
        #expect(synthesizer.tracker.isIdle)
    }

    @Test("Re-triggering the same playOnce source with cancelPrevious restarts it cleanly")
    func restartSameSource() {
        let (runner, synthesizer, _) = makeRunner()
        let hold = macro([
            .keyDown(keyCode: keyA, modifiers: []), .delay(milliseconds: 100), .keyUp(keyCode: keyA, modifiers: []),
        ])
        runner.trigger(hold, source: .button(.button1))
        #expect(runner.trigger(hold, source: .button(.button1)) == .started)
        #expect(synthesizer.calls == [.keyDown(keyA, []), .keyUp(keyA, []), .keyDown(keyA, [])])
        #expect(synthesizer.tracker.holdCount(ofKey: keyA) == 1)
    }

    @Test("ignoreWhileRunning drops triggers until the running macro finishes")
    func ignoreWhileRunning() {
        let (runner, synthesizer, scheduler) = makeRunner()
        runner.trigger(macro([.keyTap(KeyCombo(keyCode: keyA)), .delay(milliseconds: 200)]), source: .button(.button1))

        let ignored = macro(.playOnce, .ignoreWhileRunning, [.keyTap(KeyCombo(keyCode: keyS))])
        #expect(runner.trigger(ignored, source: .button(.button2)) == .ignored)
        #expect(runner.trigger(ignored, source: .button(.button1)) == .ignored)
        #expect(synthesizer.calls == [.keyTap(keyA, [])])

        scheduler.advance(milliseconds: 200)
        #expect(!runner.isRunning)
        #expect(runner.trigger(ignored, source: .button(.button2)) == .completed)
        #expect(synthesizer.calls == [.keyTap(keyA, []), .keyTap(keyS, [])])
    }
}

@Suite("MacroRunner: cancellation safety")
@MainActor
struct MacroRunnerSafetyTests {
    @Test("Mid-delay cancel aborts the delay and releases the macro's keys newest first")
    func midDelayCancel() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let source = MacroSource.button(.button3)
        runner.trigger(
            macro([
                .keyDown(keyCode: keyA, modifiers: [.command]),
                .keyDown(keyCode: keyS, modifiers: []),
                .delay(milliseconds: 5_000),
                .keyUp(keyCode: keyS, modifiers: []),
                .keyUp(keyCode: keyA, modifiers: [.command]),
            ]), source: source)
        #expect(synthesizer.tracker.activeKeys == [keyA, keyS])

        #expect(runner.cancel(source: source))
        #expect(synthesizer.calls.suffix(2) == [.keyUp(keyS, []), .keyUp(keyA, [.command])])
        #expect(synthesizer.tracker.isIdle)
        #expect(scheduler.pendingCount == 0)

        let count = synthesizer.calls.count
        scheduler.advance(milliseconds: 5_000)
        #expect(synthesizer.calls.count == count)
        #expect(!runner.cancel(source: source))
    }

    @Test("Unbalanced keyDown steps are released when the macro completes")
    func unbalancedCompletion() {
        let (runner, synthesizer, scheduler) = makeRunner()
        runner.trigger(
            macro([
                .keyDown(keyCode: keyA, modifiers: [.shift]),
                .delay(milliseconds: 10),
                .keyTap(KeyCombo(keyCode: keyS)),
            ]), source: .button(.button1))
        scheduler.advance(milliseconds: 10)
        #expect(synthesizer.calls == [.keyDown(keyA, [.shift]), .keyTap(keyS, []), .keyUp(keyA, [.shift])])
        #expect(synthesizer.tracker.isIdle)
    }

    @Test("cancelAll leaves zero macro-held keys and preserves a regular button's hold")
    func cancelAllPreservesRegularHold() {
        let (runner, synthesizer, scheduler) = makeRunner()
        // A regular keyHold button holds Left Arrow.
        synthesizer.keyDown(leftArrow, modifiers: [])

        runner.trigger(
            macro(
                .toggleRepeat, .cancelPrevious,
                [
                    .keyDown(keyCode: leftArrow, modifiers: []),
                    .keyDown(keyCode: keyS, modifiers: [.shift]),
                    .mouseClick(button: .left, clickCount: 1),
                    .delay(milliseconds: 1_000),
                ]), source: .control("left"))
        #expect(synthesizer.tracker.holdCount(ofKey: leftArrow) == 2)

        runner.cancelAll()
        #expect(!runner.isRunning)
        #expect(scheduler.pendingCount == 0)
        #expect(synthesizer.tracker.activeKeys == [leftArrow])
        #expect(synthesizer.tracker.holdCount(ofKey: leftArrow) == 1)
        #expect(synthesizer.tracker.activeModifiers.isEmpty)
        #expect(!synthesizer.calls.contains(.releaseAll))

        let count = synthesizer.calls.count
        runner.cancelAll()
        scheduler.advance(milliseconds: 5_000)
        #expect(synthesizer.calls.count == count)
    }

    @Test("A keyUp for a key the macro does not hold never releases another control's hold")
    func foreignKeyUpSkipped() {
        let (runner, synthesizer, _) = makeRunner()
        synthesizer.keyDown(leftArrow, modifiers: [])
        runner.trigger(macro([.keyUp(keyCode: leftArrow, modifiers: [])]), source: .button(.button1))
        #expect(synthesizer.calls == [.keyDown(leftArrow, [])])
        #expect(synthesizer.tracker.isHeld(key: leftArrow))
    }

    @Test("A repeating macro holds each key once, however many iterations run")
    func repeatedKeyDownHeldOnce() {
        let (runner, synthesizer, scheduler) = makeRunner()
        let source = MacroSource.button(.button1)
        runner.trigger(
            macro(
                .repeatWhileHeld, .cancelPrevious,
                [
                    .keyDown(keyCode: keyA, modifiers: []),
                    .mouseClick(button: .left, clickCount: 1),
                    .delay(milliseconds: 50),
                ]), source: source)
        scheduler.advance(milliseconds: 200)
        #expect(synthesizer.calls.filter { $0 == .keyDown(keyA, []) }.count == 1)
        #expect(synthesizer.calls.filter { $0 == .mouseClick(.left, 1) }.count == 5)
        #expect(synthesizer.tracker.holdCount(ofKey: keyA) == 1)

        runner.release(source: source)
        #expect(synthesizer.calls.last == .keyUp(keyA, []))
        #expect(synthesizer.tracker.isIdle)
    }
}

@Suite("MacroRunner: active state and Accessibility")
@MainActor
struct MacroRunnerStateTests {
    @Test("activeButtons and onActiveButtonsChange follow start, finish, cancel, and overlap")
    func activeButtonsTransitions() {
        let (runner, _, scheduler) = makeRunner()
        var changes: [Set<MappableButton>] = []
        runner.onActiveButtonsChange = { changes.append($0) }
        let timed = macro([.keyTap(KeyCombo(keyCode: keyA)), .delay(milliseconds: 100)])

        runner.trigger(timed, source: .button(.button3))
        #expect(runner.activeButtons == [.button3])
        #expect(runner.isRunning)
        scheduler.advance(milliseconds: 100)
        #expect(changes == [[.button3], []])

        // A synchronous macro never blinks.
        runner.trigger(macro([.keyTap(KeyCombo(keyCode: keyA))]), source: .button(.button1))
        #expect(changes.count == 2)

        // Non-button sources are active but have no LED.
        runner.trigger(timed, source: .control("clockwise"))
        #expect(runner.activeSources == [.control("clockwise")])
        #expect(runner.activeButtons.isEmpty)
        #expect(changes.count == 2)

        // cancelPrevious hands over in one notification.
        runner.trigger(timed, source: .button(.button1))
        runner.trigger(timed, source: .button(.button2))
        #expect(changes.suffix(2) == [[.button1], [.button2]])
        #expect(runner.activeMacro(for: .button(.button2)) == timed)

        runner.cancelAll()
        #expect(changes.last == [])
        #expect(runner.activeButtons.isEmpty)
    }

    @Test("A trigger while Accessibility is not trusted starts nothing and posts nothing")
    func notTrustedAtTrigger() {
        let (synthesizer, poster, access) = makeSynthesizer(trusted: false)
        let scheduler = ManualMacroScheduler()
        let runner = MacroRunner(synthesizer: synthesizer, scheduler: scheduler)

        let result = runner.trigger(
            macro([.keyTap(KeyCombo(keyCode: keyA)), .delay(milliseconds: 100)]),
            source: .button(.button1))
        #expect(result == .accessibilityNotTrusted)
        #expect(!runner.isRunning)
        #expect(poster.events.isEmpty)
        #expect(access.checks > 0)
    }

    @Test("Revoking Accessibility mid-macro ends it and releases its keys best effort")
    func revokedMidMacro() {
        let (synthesizer, poster, access) = makeSynthesizer(trusted: true)
        let scheduler = ManualMacroScheduler()
        let runner = MacroRunner(synthesizer: synthesizer, scheduler: scheduler)
        var changes: [Set<MappableButton>] = []
        runner.onActiveButtonsChange = { changes.append($0) }

        runner.trigger(
            macro([
                .keyDown(keyCode: keyA, modifiers: []),
                .delay(milliseconds: 100),
                .keyTap(KeyCombo(keyCode: keyS)),
                .delay(milliseconds: 100),
                .keyTap(KeyCombo(keyCode: keyD)),
            ]), source: .button(.button2))
        #expect(synthesizer.tracker.isHeld(key: keyA))
        _ = poster.take()

        access.isTrusted = false
        scheduler.advance(milliseconds: 100)
        #expect(!runner.isRunning)
        #expect(synthesizer.tracker.isIdle)
        #expect(poster.events.map(\.kind) == [.keyUp(keyA)])
        #expect(scheduler.pendingCount == 0)
        #expect(changes == [[.button2], []])
    }

    @Test("A running toggle can still be toggled off after Accessibility is revoked")
    func toggleOffWhileNotTrusted() {
        let (synthesizer, _, access) = makeSynthesizer(trusted: true)
        let runner = MacroRunner(synthesizer: synthesizer, scheduler: ManualMacroScheduler())
        let toggle = macro(.toggleRepeat, .cancelPrevious, [.delay(milliseconds: 100)])
        #expect(runner.trigger(toggle, source: .button(.button1)) == .started)
        access.isTrusted = false
        #expect(runner.trigger(toggle, source: .button(.button1)) == .toggledOff)
        #expect(!runner.isRunning)
    }
}

@Suite("MacroRunner: TaskMacroScheduler")
@MainActor
struct TaskMacroSchedulerTests {
    /// Yields until `condition` holds (bounded), letting main-actor tasks run.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<1_000 where !condition() {
            await Task.yield()
        }
    }

    @Test("Multi-second delays run instantly through an injected sleep")
    func injectedSleep() async {
        var slept: [Duration] = []
        let scheduler = TaskMacroScheduler(sleep: { slept.append($0) })
        let synthesizer = FakeEventSynthesizer()
        let runner = MacroRunner(synthesizer: synthesizer, scheduler: scheduler)

        runner.trigger(
            macro([
                .keyTap(KeyCombo(keyCode: keyA)),
                .delay(milliseconds: 5_000),
                .keyTap(KeyCombo(keyCode: keyS)),
                .delay(milliseconds: 60_000),
                .keyTap(KeyCombo(keyCode: keyD)),
            ]), source: .button(.button1))
        await settle { !runner.isRunning }

        #expect(!runner.isRunning)
        #expect(slept == [.milliseconds(5_000), .milliseconds(60_000)])
        #expect(synthesizer.calls == [.keyTap(keyA, []), .keyTap(keyS, []), .keyTap(keyD, [])])
    }

    @Test("Cancelled work never runs, even when the sleep ignores cancellation")
    func cancelledWorkNeverRuns() async {
        var sleeps = 0
        let scheduler = TaskMacroScheduler(sleep: { _ in sleeps += 1 })
        var ran = false
        let work = scheduler.schedule(after: .seconds(1)) { ran = true }
        work.cancel()
        await settle { sleeps > 0 }
        for _ in 0..<20 { await Task.yield() }
        #expect(!ran)

        let kept = scheduler.schedule(after: .seconds(1)) { ran = true }
        await settle { ran }
        #expect(ran)
        withExtendedLifetime(kept) {}
    }

    @Test("The default Task.sleep is cancelled immediately by cancel(source:)")
    func defaultSleepCancellation() async {
        let synthesizer = FakeEventSynthesizer()
        let runner = MacroRunner(synthesizer: synthesizer)
        let source = MacroSource.button(.button1)
        runner.trigger(
            macro([
                .keyDown(keyCode: keyA, modifiers: []),
                .delay(milliseconds: 60_000),
                .keyTap(KeyCombo(keyCode: keyS)),
            ]), source: source)
        for _ in 0..<20 { await Task.yield() }
        #expect(runner.cancel(source: source))
        #expect(synthesizer.tracker.isIdle)
        for _ in 0..<20 { await Task.yield() }
        #expect(synthesizer.calls == [.keyDown(keyA, []), .keyUp(keyA, [])])
    }
}
