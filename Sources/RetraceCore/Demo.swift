import Foundation

/// Fictional corpus used by both the in-app preview and the retrieval benchmark.
public enum Demo {
    private static func example(
        _ id: String, _ title: String, _ decemberDay: Int, _ passages: [Passage]
    ) -> Document {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: decemberDay, hour: 12))
        return Document(id: id, title: title, date: date, revision: "demo-1", passages: passages)
    }

    private static func chat(_ question: String, _ reply: String) -> [Passage] {
        [
            Passage(text: question, speaker: "You", location: "Turn 1"),
            Passage(text: reply, speaker: "Assistant", location: "Turn 2")
        ]
    }

    private static func note(_ sections: (String, String)...) -> [Passage] {
        sections.enumerated().map { index, section in
            Passage(text: section.1, heading: section.0, location: "Section \(index + 1)")
        }
    }

    public static let documents: [SourceKind: [Document]] = [
        .codex: [
            example("jobs", "Delayed jobs", 11, chat(
                "Why did we start with a 30-second retry window?",
                "It matched the old queue timeout. New load tests suggest we can halve it."
            )),
            example("runner", "Investigate the nightly build", 4, chat(
                "Which run first failed after upgrading the simulator?",
                "BUILD_7421 failed because the runner was out of disk space."
            )),
            example("schema", "Moving the customer table", 17, chat(
                "How do we move customers without losing new writes?",
                "The migration plan starts with dual writes before the backfill."
            )),
            example("calendar", "Sharing calendar changes", 1, chat(
                "Can I share only the start and end times?",
                "Yes. Publish availability without event details."
            ))
        ],
        .claude: [
            example("delivery", "Failed deliveries", 14, chat(
                "What should the delivery worker do if the queue is down?",
                "Stop trying to resend a failed job after 15 seconds."
            )),
            example("release", "Shipping the next build", 7, chat(
                "What did we miss on the last launch?",
                "Add a rollback rehearsal to the release checklist before shipping."
            )),
            example("power", "Background polling", 10, chat(
                "Can we quantify battery drain while the app is idle?",
                "Run a second test with background polling disabled."
            )),
            example("images", "Media library cleanup", 5, chat(
                "What should we do with duplicate photos?",
                "Save the original pictures on an external hard drive."
            ))
        ],
        .obsidian: [
            example("worker", "Worker retry policy", 18, note(
                ("Timing", "We chose a 15-second retry window after the load test."),
                ("Monitoring", "Track abandoned jobs separately from successful deliveries.")
            )),
            example("payments", "Payments runbook", 15, note(
                ("Triage", "Check the transaction state before contacting support."),
                ("Declined cards", "ERR-PAY-204 means the card has expired.")
            )),
            example("lab", "Mobile lab notebook", 12, note(
                ("Control trial", "Battery drain fell by half when polling stopped."),
                ("Next test", "Repeat on an older phone with low power mode enabled.")
            )),
            example("log", "Architecture records", 3, note(
                ("Format", "The decision log lists alternatives and trade-offs."),
                ("Review", "Revisit assumptions at the end of every quarter.")
            ))
        ],
        .appleNotes: [
            example("questions", "Follow-up questions", 19, note(
                ("Billing", "How long should we keep trying a failed payment?")
            )),
            example("launch", "Launch meeting", 8, note(
                ("Before Friday", "Send the release checklist to the support team."),
                ("After launch", "Reserve an hour to review customer reports.")
            )),
            example("trip", "Weekend in Montréal", 2, note(
                ("Travel", "Take the morning train and walk to the old town."),
                ("Overnight", "Cheap hotels near the station cost $90 per night.")
            )),
            example("supper", "Dinner for four", 6, note(
                ("Sauce", "Simmer the tomatoes with garlic and olive oil."),
                ("Main dish", "Boil spaghetti until it is al dente.")
            )),
            example("cutover", "Data team follow-up", 16, note(
                ("Wednesday", "Review the migration plan with the database team.")
            ))
        ]
    ]
}
