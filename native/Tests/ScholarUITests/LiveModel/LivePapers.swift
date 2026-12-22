import AppKit
import CoreText
import Testing

/// Two invented papers. Nothing in them is known from elsewhere, so a right answer can only come from the text.
/// The first page is long, as in print. "Anchor" means a stored token on page 2 and a reader's rating on page 5.
/// Page 6 has the surprise: the learned gate, which everything before praises, turns out to do nothing.
struct LivePaper: Sendable {
    var name: String
    /// A line starting with "# " is a heading.
    var pages: [String]

    /// Letter pages without an outline, so the sections have to be worked out from the headings.
    func pdf() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for (index, page) in pages.enumerated() {
            let text = NSMutableAttributedString()
            for line in page.components(separatedBy: "\n") {
                let isHeading = line.hasPrefix("# ")
                let shown = isHeading ? String(line.dropFirst(2)) : line
                let font = isHeading ? NSFont.boldSystemFont(ofSize: 12) : NSFont(name: "Times New Roman", size: 9) ?? .systemFont(ofSize: 8.5)
                let style = NSMutableParagraphStyle()
                style.paragraphSpacing = 5
                text.append(NSAttributedString(string: shown + "\n", attributes: [.font: font, .paragraphStyle: style]))
            }
            context.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(), CGPath(rect: box.insetBy(dx: 60, dy: 50), transform: nil), nil)
            #expect(CTFrameGetVisibleStringRange(frame).length == text.length, "Page \(index + 1) does not fit")
            CTFrameDraw(frame, context)
            context.endPDFPage()
        }
        context.closePDF()

        return data as Data
    }

    /// The first paper with as much on a page as two narrow columns hold: the first page and any other are too much
    /// for one question.
    static let dense: LivePaper = {
        let pages = tidal.pages
        return LivePaper(name: "Tidal attention, two columns.pdf", pages: [pages[0] + "\n" + pages[1], pages[2] + "\n" + pages[3], pages[4] + "\n" + pages[5], pages[6], pages[7]])
    }()

    static let tidal = LivePaper(name: "Tidal attention.pdf", pages: [
        """
        Tidal Attention: Rhythmic Gating for Reading Long Documents
        Ines Varga, Tomasz Oduya, Hyejin Marsh. Institute for Machine Reading, Port Leith
        # Abstract
        Language models that read long documents one window at a time tend to forget what they read early on. We introduce tidal attention, a small addition to a recurrent reader that opens and closes access to an external memory in a regular rhythm. Between openings the model reads locally and cheaply. When the gate opens, the model exchanges information with a store of saved tokens. On LongShelf, a benchmark of 1,840 questions about whole books, tidal attention raises accuracy from 58.3 to 71.4 while adding less than two percent to the parameter count. We also ask readers to rate the answers, and we close with an ablation that complicates the explanation we had expected to give.
        # 1 Introduction
        People do not read a long book with even attention. They skim, pause, look back, and skim again. Studies of eye movement in long texts describe regular returns to earlier passages, and these returns grow more common as a text becomes harder. Recurrent readers have no such habit. They compress everything they have seen into a state of fixed size and update it at every token, so that the trace of an early chapter is overwritten many thousands of times before the last chapter begins.
        Several remedies have been proposed. Longer windows let a transformer look at more text at once, but the cost of attention grows with the square of the window, and accuracy falls for facts in the middle of the window even when they fit. Retrieval systems keep the whole text outside the model and fetch passages when asked, but a retriever that has not read the book cannot know which passages will matter later. Compressive memories keep a summary of older states, and lose exact wording, names and numbers in the process.
        We take a different path. Our starting point is a simple question: what if a model could look back only at certain moments, and what if those moments came at regular intervals? A fixed rhythm has practical advantages. The memory can be laid out in blocks that match the rhythm, so that reads and writes are batched. The cost of looking back is known in advance. And because the model cannot look back at will, it has a reason to save what it will need.
        The mechanism is a scalar gate that follows a cosine wave over token positions, much like a tide. At high tide the reader can attend to the store. At low tide it reads on its own. The height and shift of the wave are learned for each layer, so that some layers look back often and others rarely. We call the result tidal attention.
        This paper makes four contributions. First, we describe the gate and the store and give the training objective in full, including the penalty that keeps the gate closed most of the time. Second, we compare a tidal reader with four baselines of the same size on question answering over whole books. Third, we collect ratings from trained readers, since exact match punishes answers that are right but worded differently. Fourth, we take the mechanism apart, one component at a time, to find out which parts are responsible for the gain. Code and saved models are available from the authors on request.
        We restrict ourselves to English fiction and history books published before 1928. We do not study dialogue, source code or languages other than English, and we make no claim about models larger than 1.3 billion parameters. The remainder of the paper follows the order of the contributions above.
        A note on terms. We say reader for the model and rater for a person who judges its answers. A window is the span of 512 tokens that the reader processes in one step. The store is the external memory. A position is a token index counted from the start of the book, never from the start of the window, because the rhythm of the gate runs through the whole book without restarting.
        """,
        """
        # 2 The Tidal Reader
        The tidal reader is a stack of twelve recurrent layers. Every layer owns a gate and shares one store with the others. This section describes the store and the tokens kept in it.
        # 2.1 Anchors and the store
        The store holds anchors. An anchor is a token whose hidden state is saved, unchanged, at the moment a window ends. The model scores the 512 tokens of a window and keeps the 8 with the highest scores, so a book of 100,000 tokens leaves about 1,560 anchors behind. Anchors are never updated after they have been saved. This is the main difference from compressive memories, which rewrite old entries whenever new ones arrive.
        We chose unchanged states for two reasons. Exact names and numbers survive, because nothing blends them with later text. And the store can be written to disk, since a saved anchor will never be needed for gradient computation again. The score of a token is the dot product of its hidden state with a learned vector u, and no auxiliary labels are used to train it.
        When the store is full, the oldest anchor with the lowest score is dropped. In our experiments the store has room for 4,096 anchors, which no book in the training set exceeds. Dropping therefore plays no part in the results we report, and we mention it only so that others can apply the method to longer texts.
        # 2.2 Reading from the store
        When a layer reads, its hidden state forms a query over all anchors by ordinary scaled dot-product attention. The result, r, is not added to the hidden state directly. It is first multiplied by the value of the gate at the current position, which the next section defines. If the gate is closed the layer behaves exactly like a plain recurrent layer, and the read can be skipped altogether.
        The number of attention heads used for reading is four in every layer. We tried one, two and eight heads in pilot runs on a tenth of the data. One head was clearly worse, and there was no measurable difference between four and eight.
        """,
        """
        # 3 The Gate
        The gate decides how much of what is read from the store reaches the hidden state. For position t the gate of a layer is
        g(t) = σ(α · cos(2πt / P + φ) + β)        (1)
        where σ is the logistic function, P is the period, α is the amplitude, φ is the phase and β is the bias. The period is fixed at P = 2,048 tokens for all layers, that is, four windows. The amplitude, the phase and the bias are learned separately for each layer. The new hidden state is
        h′(t) = h(t) + g(t) · W r(t)        (2)
        with W a learned projection. A large amplitude makes the gate switch sharply between open and closed. An amplitude of zero turns the gate into a constant, σ(β), and removes the rhythm. A negative bias keeps the gate closed for most of the period.
        # 3.1 Training objective
        We train the reader on next-token prediction with a penalty on the mean value of the gate:
        L = L_next + λ · (1/T) · Σ g(t)        (3)
        The penalty weight is λ = 0.03. Without the penalty the gate drifts open and stays open, and the reader becomes an ordinary memory network that consults the store at every token. With it, the mean gate value settles at 0.21, so that a layer reads from the store at about one position in five.
        The period was chosen on validation data from the set 512, 1,024, 2,048 and 4,096. Accuracy varied by less than one point between 1,024 and 4,096, and fell by 3.8 points at 512, where the gate opens once in every window and the reader hardly has time to gather anything new between two looks at the store.
        # 3.2 Initialisation
        Amplitudes start at 4.0, biases at −2.0, and phases are spread evenly over the twelve layers, so that at every position some layer is near high tide. Starting all layers in phase made training unstable in two of five runs.
        """,
        """
        # 4 Experiments
        # 4.1 Data
        LongShelf contains 1,840 questions about 230 books, eight questions for each book. The mean length of a book is 96,000 tokens. Half of the questions can be answered from a single paragraph. The other half need facts from two places that are at least 20,000 tokens apart, and we call these distant questions. We use 180 books for training, 20 for validation and 30 for testing.
        # 4.2 Baselines
        We compare five systems. The plain reader is our recurrent stack without gate and store. The window transformer sees the last 8,192 tokens. The retriever fetches ten paragraphs by dense similarity. The compressive reader keeps 1,024 averaged states. The tidal reader is the complete model of sections 2 and 3. All systems have between 1.24 and 1.27 billion parameters and were trained for the same number of tokens, 48 billion.
        # 4.3 Main results
        Table 1. Accuracy on the test books, in percent. The second number covers distant questions only.
        Plain reader: 58.3 overall, 41.0 distant.
        Window transformer: 60.2 overall, 42.7 distant.
        Retriever: 66.8 overall, 51.9 distant.
        Compressive reader: 63.5 overall, 50.3 distant.
        Tidal reader: 71.4 overall, 63.2 distant.
        The tidal reader is 4.6 points better than the retriever, the strongest baseline, and the difference is larger for distant questions, 11.3 points. The standard deviation over three training runs is 0.6 points for the tidal reader and at most 0.9 for the others.
        # 4.4 Cost
        Reading a book of average length takes the tidal reader 41 seconds on one accelerator, against 38 for the plain reader and 97 for the window transformer. The store of an average book needs 23 megabytes. Training took 19 days on 16 accelerators.
        """,
        """
        # 5 Human Evaluation
        Exact match is a harsh judge. An answer such as "her elder brother" is counted as wrong when the key says "Edmund", although both name the same person. We therefore asked twelve trained raters, all with a degree in literature, to judge 600 answers from three systems on a scale from 1 to 7.
        # 5.1 Anchors for the rating scale
        Raters use a scale differently. Some never give a 7, others avoid the lower half. To make the ratings comparable we gave every rater the same five anchors before each session. An anchor here is an example answer with an agreed score: the rater sees the question, the answer and the score that the authors and two outside judges settled on. Anchors were placed at 1, 3, 4, 5 and 7. Raters could return to them at any time, and on average they did so four times in a session of fifty answers.
        With these anchors the agreement between raters, measured by Krippendorff's alpha, rose from 0.52 in a pilot to 0.78 in the study. The anchors have nothing to do with the tokens kept in the store. We keep the word because it is the usual one in the literature on rating scales.
        # 5.2 Ratings
        The mean rating was 5.3 for the tidal reader, 4.6 for the retriever and 3.9 for the plain reader. The order agrees with exact match, but the distance between the tidal reader and the retriever is larger for the raters, who often noted that the retriever gave the right fact about the wrong person. Of the 200 answers of the tidal reader, raters marked 23 as fluent but unsupported by the book. For the retriever this number was 41.
        # 5.3 What raters disliked
        Raters could leave a comment. The most common complaint about the tidal reader was answers that name a place but not the chapter where the event happens. The second was old-fashioned wording, copied from the books. No rater reported an offensive answer.
        """,
        """
        # 6 Taking the Mechanism Apart
        We expected this section to confirm the account given so far, in which the model learns when to look back. It does not. We replaced the learned gate with a frozen one: the amplitude, phase and bias of every layer were drawn at random before training and never changed. The frozen reader reaches 71.2 percent on the test books. The learned gate reaches 71.4. The difference is well inside the deviation between runs, and on distant questions the frozen gate is ahead, 63.5 against 63.2.
        In other words, learning the gate contributes nothing that we can measure. The rhythm does not have to fit the text, and it does not have to fit the layer.
        # 6.1 What does matter
        Table 2. Accuracy on the test books after removing one component.
        Complete model: 71.4.
        Frozen random gate: 71.2.
        Gate always open: 64.9.
        No penalty (λ = 0): 65.3.
        Anchors averaged instead of kept unchanged: 62.7.
        Random tokens saved instead of the best-scored: 66.0.
        The largest loss comes from averaging the anchors, 8.7 points. The second largest comes from leaving the gate open. We read these numbers as follows. The reader gains because it must do without the store most of the time, and because what it finds there is exact. When the store is always available the reader leans on it and stops carrying facts in its own state. Any interruption will do, as long as it is regular enough for the reader to adapt to it.
        # 6.2 A control without rhythm
        To test the last point we opened the gate at random positions, with the same mean value of 0.21. Accuracy fell to 67.1. Regularity therefore matters, although learning does not. We did not foresee this result, and the title of the paper would be different if we had.
        """,
        """
        # 7 Limitations and Discussion
        # 7.1 Limits of the study
        Our books were published before 1928 and most of them are novels. Their chapters are of similar length, which may favour a fixed period. We tested a small set of 14 technical manuals, where chapter lengths vary by a factor of thirty, and there the gain over the plain reader shrank from 13.1 points to 4.2. We therefore do not recommend a fixed period for manuals, statutes or other texts of irregular structure without further tests.
        The store costs little at the size we use, but its size grows with the length of the text. For a library of a thousand books, kept in one store, reading from it would dominate the running time. We tried to cluster the anchors and to search only the nearest clusters. This made reading eleven times faster and cost 2.4 points. A better index is the most pressing piece of future work.
        We also saw one kind of error more often with the tidal reader than with any baseline. When two characters share a surname, the reader mixes them up in 17 percent of the questions about either of them, against 9 percent for the retriever. The reason appears to be that the scoring vector prefers surnames and rarely keeps the first name next to them. Saving pairs of neighbouring tokens halved this error in a pilot but doubled the size of the store.
        # 7.2 Energy and access
        Training one tidal reader used 4.1 megawatt hours. The work reported here, with all baselines, repeated runs and ablations, used 61 megawatt hours. We offset none of it, and report the numbers so that others can decide whether a repetition is worthwhile. The saved models can be used on a laptop with 16 gigabytes of memory at about nine tokens per second.
        # 7.3 Advice for practice
        For anyone who wants to use the method we suggest the following. Freeze the gate and save the effort of learning it. Keep the anchors unchanged, whatever else is simplified. Spread the phases over the layers, since starting them together made training unstable. Do not leave out the penalty. If the texts are irregular, use the retriever instead, or combine the two: a tidal reader that also receives three retrieved paragraphs reached 74.0 percent, the best number we have seen on LongShelf.
        # 8 Conclusion
        A recurrent reader that looks back at regular intervals answers questions about whole books better than larger windows, retrieval or compressive memory do. The benefit comes from exact storage and from regular interruption, not from learning when to look.
        """,
        """
        # References
        [1] A. Lindqvist and B. Rowe. Eye movements in the reading of long texts. Journal of Reading Research, 14(2), 2011.
        [2] C. Imre. Compressive states for recurrent readers. In Proceedings of the Workshop on Memory, 2019.
        [3] D. Castellanos. Krippendorff's alpha in practice. Methods in Annotation, 7(1), 2016.
        """,
    ])

    static let frozen = LivePaper(name: "Frozen rhythms.pdf", pages: [
        """
        Do Gates Need to Learn? Frozen Rhythms in Memory Models
        Oskar Lindgren and Amara Bello. University of Tromvik
        # Abstract
        Memory models often learn when to consult an external store. We ask whether they need to. Over 36 training runs on three tasks we find that fixed gates with random settings match learned gates on two tasks and fall behind on the third, dialogue, where turns have no regular length. We offer a simple rule for deciding in advance whether learning the gate is worth its cost.
        # 1 Introduction
        A gate that opens and closes access to memory can be learned, or it can be set once and left alone. Learned gates are the default, and few papers report what happens without learning. We train the same memory model with learned and frozen gates and compare the two on questions about books, on summaries of meetings and on dialogue.
        """,
        """
        # 2 Method
        Our base model is a transformer of 350 million parameters with a store of 2,000 slots. The gate follows a square wave rather than a cosine: it is either fully open or fully closed. The period of the wave is 700 tokens. In the learned condition the period and the shift are trained with a straight-through estimator. In the frozen condition both are drawn at random.
        # 2.1 Anchor layers
        We attach the gate to layers 6 and 18 only, and call these the anchor layers, because the other layers are free to drift while these two keep contact with the store. An anchor layer costs 1.9 times as much to run as an ordinary one.
        """,
        """
        # 3 Results
        Table 1. Learned gate against frozen gate, mean of six runs.
        Books: 54.8 learned, 54.6 frozen.
        Meetings: 38.1 learned, 38.4 frozen.
        Dialogue: 61.7 learned, 55.2 frozen.
        On books and meetings the difference is smaller than the deviation between runs. In dialogue the learned gate is 6.5 points better. Inspection shows that it learns to open at the start of a turn, something no fixed rhythm can do.
        # 3.1 A rule of thumb
        Measure the coefficient of variation of the segment lengths, be they chapters, agenda items or turns. Below 0.6 a frozen gate was as good as a learned one in all our runs. Above it, learning paid off. For our dialogues the value is 1.3.
        """,
        """
        # 4 Discussion
        Learning the gate made training 22 percent slower. For regular texts that time is wasted. We caution that our largest model has 350 million parameters and that larger models may use a learned gate better. We did not ask people to judge the output, so all our numbers rest on automatic scores.
        # 5 Conclusion
        Freeze the gate for regular texts and learn it for irregular ones.
        """,
    ])
}
