import Foundation

extension Gateway {
    /// Added to the plan's rules when he selected words and asked to be shown them: his choice stands in for the
    /// question of what the section is built around.
    nonisolated static let askedPlanRules = """
        This time the learner selected the words under THE LEARNER'S WORDS and asked to be shown them. Pick the one \
        mechanism those words are about, even when it is a side example or a detail of the section, and even when the \
        section is a survey. Use the rest of the section to get it right. A comparison or a calculation counts when \
        changing one value in it changes a result. Return exactly one pick, or none only when nothing in his words can \
        be run or changed, such as a name, a date or an opinion. "opens" and "after" are still copied from the section. \
        When there is none, "why" is one short, plain sentence to him saying why, at most 15 words.
        When THE LEARNER'S FIGURE comes instead, he pointed at one of the book's own figures, the picture above, and \
        wants to understand what it is there to teach. Pick the idea a reader should take from it, read from what is \
        drawn in it (its parts, labels, arrows and axes) and from what the section says about it, and name that idea \
        as the mechanism, not the drawing: for a diagram of a network's layers, how each layer turns the numbers it \
        gets into the ones it passes on, not the layers themselves. Prefer "stepped", so he walks through it at his \
        own pace. A chart counts when moving along it, or changing what it plots, shows why it has its shape. None \
        only for a photo, a logo or a plain list.
        When THE IDEA TO SHOW HIM comes too, Disce answered his question about those words or that figure, offered to \
        show him this, and he said yes. It settles which idea to pick: pick that one, from what the section says of it.
        """

    /// Added to a figure's brief when it brings one of the book's own figures to life.
    nonisolated static let pictureRules = """
        The picture above is the book's own figure the learner pointed at. He can already see it on the page, so \
        redrawing it, or lighting its parts in turn, teaches him nothing. Walk him through the idea it stands for: \
        open on its parts, their names and how they are laid out, so he recognises it, then go inside them and show \
        what the picture can't, with real values he can follow from one step to the next, such as the numbers one \
        layer hands the next. Each step's caption says what just happened and why. Leave out any of its parts the idea \
        doesn't need. Use its numbers when it has them. Don't guess at a label you can't read. The question can't be \
        answered by looking at the book's figure: it asks what the model does when something in it changes.
        """

    nonisolated static let planForm = Form(name: "figures", description: "The mechanism the section is about, if it has one to run.",
                                           schema: Data("""
        {"type": "object", "required": ["figures", "why"], "additionalProperties": false,
         "properties": {"figures": {"type": "array", "items": {
           "type": "object", "required": ["mechanism", "opens", "after", "shape", "changes"], "additionalProperties": false,
           "properties": {
             "mechanism": {"type": "string", "description": "What the figure shows, in at most eight words."},
             "opens": {"type": "string", "description": "The first sentence of the paragraph where the mechanism starts, copied exactly."},
             "after": {"type": "string", "description": "The sentence the explanation of the mechanism ends on, copied exactly: the mark goes after it."},
             "shape": {"type": "string", "enum": ["timed", "stepped"]},
             "changes": {"type": "string", "description": "The value the learner changes, and what it changes."}}}},
           "why": {"type": "string", "description": "One sentence: what the section is built around, and why that gets a figure or none."}}}
        """.utf8))

    nonisolated static let figureForm = Form(name: "figure", description: "One Show Me figure.", schema: Data("""
        {"type": "object", "required": ["title", "quote", "script"], "additionalProperties": false,
         "properties": {
           "title": {"type": "string", "description": "The figure's title, at most five words."},
           "quote": {"type": "string", "description": "The one sentence from the passage the figure shows at work, copied exactly."},
           "script": {"type": "string", "description": "The body of a function of P that returns the figure object."}}}
        """.utf8))

    nonisolated static let lookForm = Form(name: "look", description: "What disagrees in a figure's pictures, and the figure fixed.", schema: Data("""
        {"type": "object", "required": ["pictures", "walk", "mismatches", "script"], "additionalProperties": false,
         "properties": {
           "pictures": {"type": "string", "description": "What each picture shows, part by part."},
           "walk": {"type": "string", "description": "The run caption by caption, from the first picture to the second."},
           "mismatches": {"type": "array", "items": {"type": "string"}, "description": "Each caption that disagrees with its picture, or label that is covered, in one sentence."},
           "script": {"type": "string", "description": "The whole script with each mismatch fixed, or empty when there are none."}}}
        """.utf8))
}
