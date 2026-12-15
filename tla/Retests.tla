------------------------------ MODULE Retests ------------------------------
(* Read It Again's questions asked again in practice (Practice.reload and Practice.answer). A chapter was set aside
   with the two questions he missed there, q1 and q2. Once he has reread their passages, practice asks them first,
   cold, as retests; a miss on one gets the tutor, never another trip back to the book.

   From the code: practice for a book runs only over its window, one answer at a time on the main actor, so reading
   and practice never overlap. A model may or may not read each answer: with no key, offline, or a key out of credit,
   the grade isn't a model's, the tutor takes no turns, and he rates himself. The session holds only the two retests;
   other cards don't change what is checked. *)
EXTENDS Naturals, Sequences

Cards == {"q1", "q2"}
Order == <<"q1", "q2">>   \* reading order

VARIABLES
    asides,     \* chapters set aside for these questions: one to start with
    reread,     \* [Cards -> BOOLEAN] his reading since the set-aside passed over the card's passage
    answered,   \* [Cards -> BOOLEAN] answered since the set-aside
    open,       \* a practice session is open
    queue,      \* Practice.queue
    retests,    \* Practice.retests
    row         \* Practice.missedRow: the cold misses in a row

vars == <<asides, reread, answered, open, queue, retests, row>>

TypeOK == asides \in 1..2 /\ reread \in [Cards -> BOOLEAN] /\ answered \in [Cards -> BOOLEAN] /\ open \in BOOLEAN
          /\ queue \in Seq(Cards) /\ Len(queue) <= 4 /\ retests \subseteq Cards /\ row \in Seq(Cards)

Init == asides = 1 /\ reread = [c \in Cards |-> FALSE] /\ answered = [c \in Cards |-> FALSE] /\ open = FALSE
        /\ queue = <<>> /\ retests = {} /\ row = <<>>

\* Reading between sessions passes over a missed passage at reading pace.
Read(c) == ~open /\ asides = 1 /\ ~reread[c] /\ reread' = [reread EXCEPT ![c] = TRUE]
           /\ UNCHANGED <<asides, answered, open, queue, retests, row>>

\* Practice.reload: retests are the missed cards reread and not answered since, less those held; while any missed
\* passage is unread, the chapter's unread cards are held. Retests come first.
Start == ~open /\ asides = 1 /\
         LET held == {c \in Cards : ~reread[c]}
             again == {c \in Cards : reread[c] /\ ~answered[c]} \ held
         IN /\ open' = TRUE /\ retests' = again /\ row' = <<>>
            /\ queue' = SelectSeq(Order, LAMBDA c : c \in again)
            /\ UNCHANGED <<asides, reread, answered>>

Min(a, b) == IF a < b THEN a ELSE b
InsertAt(s, i, x) == SubSeq(s, 1, i) \o <<x>> \o SubSeq(s, i + 1, Len(s))

\* Practice.answer for the card on top. `miss` is a cold miss; `graded` says a model read the answer, so a miss went
\* to the tutor and isn't put back. Ungraded, a miss goes back in a few cards later. A retest stays one for the rest
\* of the session, so its miss never counts towards a set-aside, the first time or when it comes back.
Answer == open /\ queue /= <<>> /\ asides = 1 /\
          \E miss, graded \in BOOLEAN :
            LET c == Head(queue)
                rest == Tail(queue)
                counts == miss /\ c \notin retests
                row1 == IF counts THEN Append(row, c) ELSE <<>>
            IN /\ answered' = [answered EXCEPT ![c] = TRUE]
               /\ IF Len(row1) >= 2                    \* Practice.setAside: two misses from the chapter
                  THEN asides' = asides + 1 /\ queue' = <<>> /\ row' = <<>>
                  ELSE /\ asides' = asides /\ row' = row1
                       /\ queue' = IF miss /\ ~graded THEN InsertAt(rest, Min(3, Len(rest)), c) ELSE rest
               /\ UNCHANGED <<reread, open, retests>>

\* He leaves practice (Back to the Book, Later, Esc).
Leave == open /\ open' = FALSE /\ queue' = <<>> /\ row' = <<>> /\ retests' = {}
         /\ UNCHANGED <<asides, reread, answered>>

\* Both questions answered again: nothing about this set-aside is left. Also the end once sent back a second time.
Done == (((\A c \in Cards : answered[c]) /\ ~open) \/ asides = 2) /\ UNCHANGED vars

Next == (\E c \in Cards : Read(c)) \/ Start \/ Answer \/ Leave \/ Done

Spec == Init /\ [][Next]_vars

\* Questions asked again after rereading never send him back a second time.
OneTripBack == asides = 1
=============================================================================
