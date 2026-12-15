--------------------------- MODULE ReadAgainOffer ---------------------------
(* Read It Again's offer at the page's foot ("Answer what you missed"): ReaderModel.offerAgain() and the steps that
   call it, for one book's window and one question q he missed in a chapter that was set aside.

   From the code: Disce opens the event log once (EventLog.shared) and runs each step below as one main-actor turn.
   A book has one window, and its practice opens only over that window (PracticeView), so q is answered only in this
   window's practice. Another book's window can log answers while this one is in back. *)
EXTENDS Naturals

VARIABLE s

\* The spell of reading under way. Reading.read judges a whole spell by its pace:
\*   none      no spell, or one too short to log (window in back, practice open, just jumped or ended)
\*   over      it passed over q's passage, at reading pace so far
\*   overFast  it passed over q's passage, then pages went by faster than reading: the whole spell is a skim
Spells == {"none", "over", "overFast"}

TypeOK == s \in [active: BOOLEAN,      \* windowActive: this book's window is in front
                 practicing: BOOLEAN,  \* practice is open over the page
                 invite: {"none", "again"},
                 gap: BOOLEAN,         \* checkGap has passed since lastCheck
                 spell: Spells,
                 logReread: BOOLEAN,   \* the log holds a reading-pace spell since the set-aside over q's passage
                 answered: BOOLEAN,    \* q answered since the set-aside
                 kept: BOOLEAN,        \* rereads, the copy kept in memory, has been read from the log
                 keptStale: BOOLEAN,   \* rereads.practiced != log.practiced
                 keptReread: BOOLEAN,  \* the copy has q's passage reread
                 keptHasQ: BOOLEAN,    \* the copy still has q (not answered when it was read)
                 asksQ: BOOLEAN]       \* the practice open asks q

Init == s = [active |-> FALSE, practicing |-> FALSE, invite |-> "none", gap |-> TRUE, spell |-> "none",
             logReread |-> FALSE, answered |-> FALSE, kept |-> FALSE, keptStale |-> FALSE, keptReread |-> FALSE,
             keptHasQ |-> FALSE, asksQ |-> FALSE]

\* logSpell's write: the spell goes in the log, judged by its pace as a whole, and the copy takes it too.
Logged(t) == [t EXCEPT !.spell = "none", !.logReread = t.logReread \/ t.spell = "over",
                       !.keptReread = IF t.kept THEN t.keptReread \/ t.spell = "over" ELSE t.keptReread]

\* offerAgain(), on the state t the calling step left.
Offer(t) ==
  IF t.practicing \/ t.invite = "again" \/ ~t.gap THEN t ELSE
  LET u == IF ~t.kept \/ t.keptStale   \* read again from the log once practice was logged
           THEN [t EXCEPT !.kept = TRUE, !.keptStale = FALSE, !.keptReread = t.logReread, !.keptHasQ = ~t.answered]
           ELSE t
  IN IF ~u.keptHasQ THEN u
     \* The spell under way would make q due: settle() logs it, and offerAgain from that logSpell makes the offer.
     ELSE IF u.spell = "over" /\ ~u.keptReread THEN [Logged(u) EXCEPT !.invite = "again"]
     ELSE IF u.keptReread THEN [u EXCEPT !.invite = "again"]
     ELSE u

\* logSpell: logs a spell long enough to keep, then offerAgain().
LogSpell(t) == IF t.spell = "none" THEN t ELSE Offer(Logged(t))

Reading == s.active /\ ~s.practicing

\* A page report: moved(), then offerAgain(). He reads over q's passage at reading pace, or reads on slowly enough
\* that the spell's pace recovers.
ReadOver == Reading /\ s' = Offer([s EXCEPT !.spell = "over"])

\* He turns pages faster than reading after passing over q's passage, in the same spell.
FlipFast == Reading /\ s.spell = "over" /\ s' = Offer([s EXCEPT !.spell = "overFast"])

\* The spell ends while he stays: three minutes idle (ReadingClock.tick), a jump, or a section's end (settle).
SpellEnds == Reading /\ s.spell /= "none" /\ s' = LogSpell(s)

\* setActive(false): the spell is stopped and logged, then the window is in back.
Deactivate == s.active /\ s' = [LogSpell(s) EXCEPT !.active = FALSE]

\* setActive(true): moved() starts a new spell.
Activate == ~s.active /\ s' = [s EXCEPT !.active = TRUE, !.spell = "none"]

\* Another book's window logs an answer or a chapter set aside: log.practiced moves. Never q.
AnswerElsewhere == ~s.active /\ s' = [s EXCEPT !.keptStale = TRUE]

\* acceptCheck: the spell is logged, then practice opens on the offer. Practice.reload asks q only when the log has
\* its passage reread and q unanswered.
Take == Reading /\ s.invite = "again" /\
        LET t == LogSpell(s)
        IN s' = [t EXCEPT !.gap = FALSE, !.invite = "none", !.practicing = TRUE, !.spell = "none",
                          !.asksQ = t.logReread /\ ~t.answered]

\* declineCheck: Later.
PutOff == s.invite = "again" /\ s' = [s EXCEPT !.gap = FALSE, !.invite = "none"]

\* startPractice from the menu or a chapter's end, with or without an offer showing.
OpenPractice == Reading /\
                LET t == LogSpell(s)
                IN s' = [t EXCEPT !.invite = "none", !.practicing = TRUE, !.spell = "none",
                                  !.asksQ = t.logReread /\ ~t.answered]

\* He answers q in this window's practice: log.add(.answered) moves log.practiced.
AnswerQ == s.practicing /\ s.asksQ /\ ~s.answered /\ s' = [s EXCEPT !.answered = TRUE, !.keptStale = TRUE]

\* closePractice: moved() starts a new spell.
ClosePractice == s.practicing /\ s' = [s EXCEPT !.practicing = FALSE, !.asksQ = FALSE, !.spell = "none"]

TimePasses == ~s.gap /\ s' = [s EXCEPT !.gap = TRUE]

Next == ReadOver \/ FlipFast \/ SpellEnds \/ Deactivate \/ Activate \/ AnswerElsewhere \/ Take \/ PutOff
        \/ OpenPractice \/ AnswerQ \/ ClosePractice \/ TimePasses

Spec == Init /\ [][Next]_s

\* An offer showing rests on what the log holds: practice, which reads the log, will find its question.
OfferRestsOnLog == s.invite = "again" => s.logReread /\ ~s.answered

\* Taking the offer opens practice on the question it offered.
TakeAsks == [][Take => s'.asksQ]_s

\* An offer showing stays until he takes it, puts it off, or opens practice.
OfferStays == [][s.invite = "again" /\ s'.invite = "none" => Take \/ PutOff \/ OpenPractice]_s
=============================================================================
