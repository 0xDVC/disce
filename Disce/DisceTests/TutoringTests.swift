import Testing
@testable import Disce

private func turn(_ move: Move, _ say: String, _ reply: String) -> Turn { Turn(move: move, say: say, reply: reply) }

/// The tutor's decisions, with no model: each test replays grades through `Tutoring.next` and checks what it does.
struct TutoringTests {
    /// Neil's session on \u{201C}Why does putting everything on paper help?\u{201D}: he had the idea by his second answer
    /// and was asked six more narrower questions for the book's word, \u{201C}working memory\u{201D}.
    @Test func `an idea without the book's word gets the word, not more questions`() {
        let cold = Tutoring.next(turns: [], showed: .missing, reply: "it helps with offloading your thinking down",
                                 missesInRow: 0, rightCold: 1)
        #expect(cold == .ask(.narrower))
        let turns = [turn(.narrower, "What happens to your mind when you try to hold every piece of a complex task in it at once?",
                          "your mind has a relatively limited memory of things, and cramming too much doesnt hold too long")]
        #expect(Tutoring.next(turns: turns, showed: .idea, reply: turns[0].reply, missesInRow: 0, rightCold: 1) == .ask(.name))
        // Cold, too: the idea in his own words is understanding, so the word comes at once.
        #expect(Tutoring.next(turns: [], showed: .idea, reply: "x", missesInRow: 0, rightCold: 1) == .ask(.name))
        // And once named, the book's words come up; nothing more is asked.
        #expect(Tutoring.next(turns: turns + [turn(.name, "n", "")], showed: .idea, reply: "", missesInRow: 0, rightCold: 1) == .reveal)
    }

    @Test func `two narrower questions that don't land step back to a familiar case, then to the explanation`() {
        let one = [turn(.narrower, "q1?", "a1")]
        #expect(Tutoring.next(turns: one, showed: .missing, reply: "a1", missesInRow: 0, rightCold: 1) == .ask(.narrower))
        let two = one + [turn(.narrower, "q2?", "a2")]
        #expect(Tutoring.next(turns: two, showed: .missing, reply: "a2", missesInRow: 0, rightCold: 1) == .ask(.simpler))
        let after = [turn(.simpler, "s?", "s")] + two
        #expect(Tutoring.next(turns: after, showed: .missing, reply: "a2", missesInRow: 0, rightCold: 1) == .ask(.explain))
    }

    @Test func `saying he's lost steps back instead of narrowing`() {
        let lost = "not sure, i know what part of teh brain that does that and how is that related to this topic?"
        #expect(Tutoring.stuck(lost))
        #expect(Tutoring.stuck("I don't get what you mean"))
        #expect(!Tutoring.stuck("you forget"))
        #expect(!Tutoring.stuck("it halves the window when a packet is lost"))
        let turns = [turn(.narrower, "q?", lost)]
        #expect(Tutoring.next(turns: turns, showed: .missing, reply: lost, missesInRow: 0, rightCold: 1) == .ask(.simpler))
    }

    @Test func `the cold rules still hold: pushback on every third right answer, the book after a second miss`() {
        #expect(Tutoring.next(turns: [], showed: .terms, reply: "x", missesInRow: 0, rightCold: 0) == .ask(.pushback))
        #expect(Tutoring.next(turns: [], showed: .terms, reply: "x", missesInRow: 0, rightCold: 1) == .reveal)
        #expect(Tutoring.next(turns: [], showed: .missing, reply: "x", missesInRow: 1, rightCold: 1) == .reveal)
        #expect(Tutoring.next(turns: [turn(.explain, "e", "r")], showed: .missing, reply: "r", missesInRow: 0, rightCold: 1) == .reveal)
    }

    @Test func `a question already asked in other words is a repeat; a new one is not`() {
        let asked = ["You said your mind has limited memory and cramming too much doesn't hold. When you try to hold many facts at once while working, what happens to them?"]
        #expect(Grounding.repeats("You mention short term memory and a limited capacity. When you try to hold many facts and ideas in your head at once while working, what happens to them?", asked))
        #expect(!Grounding.repeats("What does writing a task down free your mind to do?", asked))
    }
}
