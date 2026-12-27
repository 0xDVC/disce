import Foundation
import Testing
@testable import Disce

private func turn(_ move: Move, _ say: String, _ reply: String) -> Turn { Turn(move: move, say: say, reply: reply) }

/// The tutor's decisions, with no model: each test replays grades through `Tutoring.next` and checks what it does.
struct TutoringTests {
    /// Once he has the idea, narrower questions can only fish for the book's word (\u{201C}working memory\u{201D}); he is given it.
    @Test func `an idea without the book's word gets the word, not more questions`() {
        let cold = Tutoring.next(turns: [], showed: .missing, reply: "it takes some of the load off",
                                 missesInRow: 0, rightCold: 1)
        #expect(cold == .ask(.narrower))
        let turns = [turn(.narrower, "What happens to your mind when you try to hold every piece of a complex task in it at once?",
                          "you can only juggle so many things in your head at once, so if you pile on more some drop out")]
        #expect(Tutoring.next(turns: turns, showed: .idea, reply: turns[0].reply, missesInRow: 0, rightCold: 1) == .ask(.name))
        // Cold, too: the idea in his own words is understanding, so the word comes at once.
        #expect(Tutoring.next(turns: [], showed: .idea, reply: "x", missesInRow: 0, rightCold: 1) == .ask(.name))
        // And once named, the book's words come up; nothing more is asked.
        #expect(Tutoring.next(turns: turns + [turn(.name, "n", "")], showed: .idea, reply: "", missesInRow: 0, rightCold: 1) == .reveal)
    }

    @Test func `a reply that gets him no closer steps back to a familiar case, then to the explanation`() {
        let one = [turn(.narrower, "q1?", "a1")]
        #expect(Tutoring.next(turns: one, showed: .missing, reply: "a1", missesInRow: 0, rightCold: 1) == .ask(.simpler))
        let after = [turn(.simpler, "s?", "s")] + one
        #expect(Tutoring.next(turns: after, showed: .missing, reply: "a1", missesInRow: 0, rightCold: 1) == .ask(.explain))
    }

    /// Judged in the comparison with the plain skill: right but unsure, he was told the idea instead of reaching it, and
    /// weighing two possibilities, he was moved to a messaging app instead of settling them on the book's case.
    @Test func `what he floats he settles himself, once, before a naming or a familiar case`() {
        let unsure = "um i think it kind of pushes it back? like if the stock goes up too much the loop brings it down again, i'm not totally sure about the other direction though"
        #expect(Tutoring.next(turns: [], showed: .idea, reply: unsure, missesInRow: 0, rightCold: 1) == .ask(.settle))
        #expect(Tutoring.next(turns: [], showed: .terms, reply: "it's a balancing loop, not sure", missesInRow: 0, rightCold: 1) == .ask(.settle))
        // Said plainly, nothing to settle.
        #expect(Tutoring.next(turns: [], showed: .idea, reply: "it pulls the stock back toward where it was, from either side", missesInRow: 0, rightCold: 1) == .ask(.name))
        let weighing = "oh ok so maybe she's just too slow ordering? or is it that she orders too much at once, im kinda mixing those up"
        let one = [turn(.narrower, "q1?", weighing)]
        #expect(Tutoring.next(turns: one, showed: .missing, reply: weighing, missesInRow: 0, rightCold: 1) == .ask(.settle))
        // Settled and still no closer: the ladder goes on as before.
        let two = one + [turn(.settle, "s?", "maybe too slow")]
        #expect(Tutoring.next(turns: two, showed: .missing, reply: "maybe too slow", missesInRow: 0, rightCold: 1) == .ask(.simpler))
    }

    /// The bridge names the book's terms for his answer to the familiar case, so a wrong answer can't go there.
    @Test func `a familiar case answered wrongly gets the explanation, and only one answered rightly the bridge`() {
        let after = [turn(.narrower, "q?", "it keeps it balanced"), turn(.simpler, "s?", "i'd just keep it steady")]
        func next(_ showed: Showed, wrong: String = "") -> Tutoring.Step {
            Tutoring.next(turns: after, showed: showed, reply: "i'd just keep it steady", missesInRow: 0, rightCold: 1, wrong: wrong)
        }
        #expect(next(.missing) == .ask(.explain))
        #expect(next(.missing, wrong: "it just stays at 80") == .ask(.explain))
        #expect(next(.idea) == .ask(.bridge))
        #expect(next(.terms) == .reveal)
    }

    /// His question is answered before the whole answer is handed over; once his questions are used up, the explanation.
    @Test func `a familiar case answered wrongly with a question gets the question answered first`() {
        let asking = "uh i'd probably just ask again, like send 'hey can u send the photos' a couple more times? but wait is this about the car thing, like she keeps reordering cars cause she can't see the ones already coming?"
        let after = [turn(.answer, "a?", "so she should cut the reaction time to two days, right?"), turn(.simpler, "s?", asking)]
        #expect(Tutoring.next(turns: after, showed: .missing, reply: asking, missesInRow: 0, rightCold: 1) == .ask(.answer))
        let answered = [turn(.answer, "a2?", "hm")] + after
        #expect(Tutoring.next(turns: answered, showed: .missing, reply: asking, missesInRow: 0, rightCold: 1) == .ask(.explain))
    }

    @Test func `saying he's lost steps back instead of narrowing`() {
        let lost = "not sure, i know what part of teh brain that does that and how is that related to this topic?"
        #expect(Tutoring.stuck(lost))
        #expect(Tutoring.stuck("I don't get what you mean"))
        #expect(!Tutoring.stuck("you forget"))
        #expect(!Tutoring.stuck("it halves the window when a packet is lost"))
        let turns = [turn(.narrower, "q?", lost)]
        #expect(Tutoring.next(turns: turns, showed: .missing, reply: lost, missesInRow: 0, rightCold: 1) == .ask(.simpler))
        #expect(Tutoring.stuck("idk"))
        #expect(Tutoring.stuck("hmm not sure tbh"))
        #expect(Tutoring.stuck("no idea what that means"))
    }

    /// Taken as lost, a hedged guess goes unread and the tutor turns away just as he reaches the book's idea.
    @Test func `a guess that ends in idk is his answer, read and asked on from`() {
        let hedged = "i guess i figured if she fixes the shortfall quicker the lot just gets back to normal sooner, so less swinging? like faster is usually better with delays, right? unless you mean it makes her overshoot or something, idk."
        #expect(!Tutoring.stuck(hedged))
        var t = turn(.answer, "Given that, what makes you expect shortening her reaction time to calm them?", hedged)
        t.closer = true
        #expect(Tutoring.next(turns: [t], showed: .missing, reply: hedged, missesInRow: 0, rightCold: 1) == .ask(.narrower))
        // With the idea but hedged, he settles it himself first, once; then he is given the word.
        #expect(Tutoring.next(turns: [t], showed: .idea, reply: hedged, missesInRow: 0, rightCold: 1) == .ask(.settle))
        let settled = [t, turn(.settle, "s?", "maybe because the cars already ordered are still coming?")]
        #expect(Tutoring.next(turns: settled, showed: .idea, reply: settled[1].reply, missesInRow: 0, rightCold: 1) == .ask(.name))
        // A question beside the hedge is answered.
        #expect(Tutoring.asks("idk, is it the delay before her orders arrive?"))
    }

    @Test func `the cold rules still hold: pushback on every third right answer, the book after a second miss`() {
        #expect(Tutoring.next(turns: [], showed: .terms, reply: "x", missesInRow: 0, rightCold: 0) == .ask(.pushback))
        #expect(Tutoring.next(turns: [], showed: .terms, reply: "x", missesInRow: 0, rightCold: 1) == .reveal)
        #expect(Tutoring.next(turns: [], showed: .missing, reply: "x", missesInRow: 1, rightCold: 1) == .reveal)
        #expect(Tutoring.next(turns: [turn(.explain, "e", "r")], showed: .missing, reply: "r", missesInRow: 0, rightCold: 1) == .reveal)
    }

    @Test func `a question already asked in other words is a repeat; a new one is not`() {
        let asked = ["You said you can only juggle so many things at once and some drop out. When you try to hold many facts at once while working, what happens to them?"]
        #expect(Grounding.repeats("You mention short term memory and a limited capacity. When you try to hold many facts and ideas in your head at once while working, what happens to them?", asked))
        #expect(!Grounding.repeats("What does writing a task down free your mind to do?", asked))
    }

    /// A question back (\u{201C}is sweating an example?\u{201D}) is answered first rather than ignored; \u{201C}is that right?\u{201D} and
    /// \u{201C}what do you mean?\u{201D} are not.
    @Test func `his question gets an answer before the next question, twice at most`() {
        let asked = "so it pulls it back the other way? is sweating an example?"
        #expect(Tutoring.asks(asked))
        #expect(!Tutoring.asks("it pulls it back down, is that right?"))
        #expect(!Tutoring.asks("what do you mean?"))
        #expect(!Tutoring.asks("it pulls it back down"))
        let one = [turn(.narrower, "q?", asked)]
        #expect(Tutoring.next(turns: one, showed: .missing, reply: asked, missesInRow: 0, rightCold: 1) == .ask(.answer))
        // With the idea floated as a question, he settles it before he is given the word.
        #expect(Tutoring.next(turns: one, showed: .idea, reply: asked, missesInRow: 0, rightCold: 1) == .ask(.settle))
        // An answer steps aside from narrowing: one narrower question, an answer that got him closer, and the next is
        // still narrower.
        var answered = turn(.answer, "q2?", "it goes back up")
        answered.closer = true
        let two = one + [answered]
        #expect(Tutoring.next(turns: two, showed: .missing, reply: "it goes back up", missesInRow: 0, rightCold: 1) == .ask(.narrower))
        let three = one + [turn(.answer, "q2?", "why does it?")]
        #expect(Tutoring.next(turns: three, showed: .missing, reply: "why does it?", missesInRow: 0, rightCold: 1) == .ask(.answer))
        let four = three + [turn(.answer, "q3?", "but what about fever?")]
        #expect(Tutoring.next(turns: four, showed: .missing, reply: "but what about fever?", missesInRow: 0, rightCold: 1) == .reveal)
        // Cold, too: a real question in the first answer is answered first. A guess with a question mark is not a question.
        #expect(Tutoring.next(turns: [], showed: .missing, reply: asked, missesInRow: 0, rightCold: 1) == .ask(.answer))
        #expect(Tutoring.next(turns: [], showed: .missing, reply: "it pulls it back?", missesInRow: 0, rightCold: 1) == .ask(.narrower))
        #expect(Tutoring.asks("it kinda amplifies the push... wait or is that the other kind of loop, the R one?"))
        #expect(Tutoring.asks("cut her reaction time? or wait, does reacting mean ordering or noticing?"))
        // Casual questions with no question mark, and asking what a word in the question means.
        #expect(Tutoring.asks("react faster? or wait, was it the perception delay she shortens... i kinda mixed those up"))
        #expect(Tutoring.asks("it keeps the change going... wait or is that the other kind of loop, what do you mean by 'where it was'"))
        #expect(!Tutoring.asks("she should react faster, then wait it out"))
        #expect(Tutoring.asks("oh i think she should react faster right? like cut her perception delay down so she sees the shortfall sooner and fixes it in two days instead of three... or wait, was it the other way around, is that what you mean by how fast she reacts?"))
        // Even so, a second cold miss in a row shows the book's words, which answer him better.
        #expect(Tutoring.next(turns: [], showed: .missing, reply: asked, missesInRow: 1, rightCold: 1) == .reveal)
    }

    @Test func `an answer is kept only as a grounded statement and then one new question`() {
        let passage = "A balancing feedback loop resists change in either direction."
        func filled(_ say: String, _ quote: String = "resists change in either direction") -> Data {
            try! JSONEncoder().encode(["say": say, "quote": quote])
        }
        let t = Grounding.turn(filled("Yes: sweating opposes the rise in heat, pushing it back. What does your body do when it gets too cold?"),
                               move: .answer, passage: passage, world: nil)
        #expect(t?.told == "Yes: sweating opposes the rise in heat, pushing it back.")
        #expect(t?.say == "What does your body do when it gets too cold?")
        // No question after it, a quote not in the passage, praise, or a question he has had: refused.
        #expect(Grounding.turn(filled("Yes, sweating opposes the rise in heat."), move: .answer, passage: passage, world: nil) == nil)
        #expect(Grounding.turn(filled("Yes, it does. What happens when it gets cold?", "pulls it up"), move: .answer, passage: passage, world: nil) == nil)
        #expect(Grounding.turn(filled("Good question, it does. What happens when it gets too cold?"), move: .answer, passage: passage, world: nil) == nil)
        #expect(Grounding.turn(filled("Yes, it does. What does your body do when it gets too cold?"), move: .answer, passage: passage, world: nil,
                               asked: ["What does your body do when it gets too cold?"]) == nil)
        // Nor one that asks what the passage says, which he hasn't in front of him.
        #expect(Grounding.turn(filled("They are all ways of writing it down. What does the passage say happens when it gets too cold?"),
                               move: .answer, passage: passage, world: nil) == nil)
        #expect(Grounding.turn(filled("You said it stays put. What does the book say the loop does next?"), move: .narrower, passage: passage, world: nil) == nil)
    }

    /// Narrowing and naming leave a wrong idea (\u{201C}long-term memory fills up\u{201D}) standing, so it is put to his own test
    /// first; one his test doesn't shift goes up the same ladder as any other stall.
    @Test func `a claim the passage contradicts gets a counter question, and the ladder when it holds`() {
        let wrong = "long-term memory gets full"
        #expect(Tutoring.next(turns: [], showed: .missing, reply: "x", missesInRow: 0, rightCold: 1, wrong: wrong) == .ask(.counter))
        // Not after a second cold miss: he hasn't read this part, and the book's words come up.
        #expect(Tutoring.next(turns: [], showed: .missing, reply: "x", missesInRow: 1, rightCold: 1, wrong: wrong) == .reveal)
        // His claim shifting under his own test is progress: another counter, if any of it is left.
        var shifting = turn(.counter, "c1?", "maybe it's the memory you use while you work")
        shifting.closer = true
        #expect(Tutoring.next(turns: [shifting], showed: .missing, reply: shifting.reply, missesInRow: 0, rightCold: 1, wrong: wrong) == .ask(.counter))
        // Held unchanged: a familiar case, where his own intuition can test it, then the explanation.
        let held = [turn(.counter, "c1?", "it still fills up")]
        #expect(Tutoring.next(turns: held, showed: .missing, reply: "it still fills up", missesInRow: 0, rightCold: 1, wrong: wrong) == .ask(.simpler))
        #expect(Tutoring.next(turns: [turn(.simpler, "s?", "s")] + held, showed: .missing, reply: "it still fills up",
                              missesInRow: 0, rightCold: 1, wrong: wrong) == .ask(.explain))
        // Once the wrong idea is gone, narrowing at what's missing goes on as usual.
        #expect(Tutoring.next(turns: [shifting], showed: .missing, reply: shifting.reply, missesInRow: 0, rightCold: 1) == .ask(.narrower))
        // And with the idea, the word.
        #expect(Tutoring.next(turns: held, showed: .idea, reply: "x", missesInRow: 0, rightCold: 1) == .ask(.name))
    }

    @Test func `a question may set the scene in the book's words but not repeat the words that give the answer`() {
        let passage = "If she covers each gap in two days instead of three, the swings grow much wider. Her trouble is that she overreacts to every gap she sees."
        let idea = "she overreacts to every gap she sees"
        let scene = try! JSONEncoder().encode(["say": "You said react faster. If she covers each gap in two days instead of three, what happens to the swings?", "quote": ""])
        #expect(Grounding.turn(scene, move: .counter, passage: passage, world: nil, idea: idea) != nil)
        let gives = try! JSONEncoder().encode(["say": "Could it be that she overreacts to every gap she sees?", "quote": ""])
        #expect(Grounding.turn(gives, move: .counter, passage: passage, world: nil, idea: idea) == nil)
        // A counter may state what happened in the idea's words, a few at a time, to set against his claim.
        let shown = try! JSONEncoder().encode(["say": "You said react faster. When she cut it from three days to two, it got worse. How does your claim explain that?", "quote": ""])
        #expect(Grounding.turn(shown, move: .counter, passage: passage, world: nil, idea: "decreasing her delay from three days to two makes it worse") != nil)
        // Without the idea's words, the whole passage is off limits, as before.
        #expect(Grounding.turn(scene, move: .narrower, passage: passage, world: nil) == nil)
    }

    @Test func `only an answer short of the idea can hold a wrong one`() {
        let passage = "A balancing feedback loop resists change in either direction."
        func label(_ showed: String, _ wrong: String) -> Verdict? {
            Grounding.label(try! JSONEncoder().encode(["showed": showed, "quote": "resists change in either direction", "missing": "", "wrong": wrong]), passage: passage)
        }
        #expect(label("missing", "it amplifies the push")?.wrong == "it amplifies the push")
        #expect(label("idea", "it amplifies the push")?.wrong == nil)
        #expect(label("missing", " ")?.wrong == nil)
    }

    /// Struggle that's going somewhere is left alone; struggle that has stopped going anywhere gets help. A rule that
    /// counts questions fails both: it cuts off a learner two good steps in, and waits as long for one going round.
    @Test func `the tutor keeps asking while he gets closer, and helps once he stops`() {
        func q(_ closer: Bool?, _ move: Move = .narrower) -> Turn { var t = turn(move, "q?", "r"); t.closer = closer; return t }
        func next(_ turns: [Turn], patience: Int = Tutoring.patience, wrong: String = "") -> Tutoring.Step {
            Tutoring.next(turns: turns, showed: .missing, reply: "r", missesInRow: 0, rightCold: 1, wrong: wrong, patience: patience)
        }
        // Two replies that each got closer: a third question, where counting would have stepped back.
        #expect(next([q(true), q(true)]) == .ask(.narrower))
        // A reply that got nowhere, even after progress, goes up a rung: the familiar case.
        #expect(next([q(true), q(false)]) == .ask(.simpler))
        // However well it's going, four questions in a row are enough: the next kind of help.
        #expect(next([q(true), q(true), q(true), q(true)]) == .ask(.simpler))
        // Patience is how many stalls in a row it waits through, and progress resets the count.
        #expect(next([q(true), q(false)], patience: 2) == .ask(.narrower))
        #expect(next([q(false), q(false)], patience: 2) == .ask(.simpler))
        #expect(next([q(false), q(true), q(false)], patience: 2) == .ask(.narrower))
        #expect(next([q(false), q(false)], patience: 3) == .ask(.narrower))
        // A wrong idea that his own test doesn't shift takes the same ladder; one that shifts gets another test.
        #expect(next([q(false, .counter)], wrong: "faster is better") == .ask(.simpler))
        #expect(next([q(true, .counter)], wrong: "faster is better") == .ask(.counter))
        // A question he asked back is neither progress nor a stall: what came before it decides.
        var asked = q(nil, .answer)
        asked.reply = "wait, does reacting mean ordering or noticing?"
        #expect(next([q(true), asked]) == .ask(.narrower))
        #expect(next([q(false), asked]) == .ask(.simpler))
    }

    /// Explaining as the fallback would hand him the idea on the first turn, before he has tried for it.
    @Test func `a move with nothing that passes the checks gives way to a narrower question before the explanation`() {
        #expect(Tutoring.fallback(.counter) == .narrower)
        #expect(Tutoring.fallback(.answer) == .narrower)
        #expect(Tutoring.fallback(.narrower) == .explain)
        #expect(Tutoring.fallback(.simpler) == .explain)
        #expect(Tutoring.fallback(.explain) == nil)
        #expect(Tutoring.fallback(.name) == nil)
    }
}

/// What Ask sends as his passage.
struct AskPassageTests {
    @Test func `code keeps its lines and indents, and prose its words`() {
        #expect(Gateway.passage("\ndef area(r):\n    return 3.14  *  r ** 2   \n") == "def area(r):\n    return 3.14 * r ** 2")
        #expect(Gateway.passage("  The cache   holds\tlines.  ") == "The cache holds lines.")
    }
}
