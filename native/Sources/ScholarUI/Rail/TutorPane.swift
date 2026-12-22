import ScholarCore
import SwiftUI

/// The Socratic tutor: a form, then a quiz section by section, then the result.
struct TutorPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    private var driver: TutorDriver {
        TutorDriver(model: model, documentID: session.document.id, pageCount: session.pageCount)
    }

    var body: some View {
        Group {
            if let tutor = driver.session, tutor.isUnderWay || tutor.isCompleted {
                TutorSessionView(reader: session, tutor: tutor, driver: driver)
            } else {
                TutorSetupView(reader: session, setup: session.tutorSetup) { driver.start($0) }
            }
        }
        .id(session.document.id)
    }
}
