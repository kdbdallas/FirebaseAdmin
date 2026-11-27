import SwiftData
import SwiftUI

struct SentLogView: View {
    @Query private var items: [SentMessage]

    init(projectID: String) {
        _items = Query(filter: #Predicate<SentMessage> { $0.projectID == projectID },
                       sort: \.sentAt, order: .reverse)
    }

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("Nothing sent yet", systemImage: "paperplane")
            }
            ForEach(items) { m in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(m.title.isEmpty ? (m.body.isEmpty ? "(data only)" : m.body) : m.title).font(.headline).lineLimit(1)
                        if m.validateOnly { Text("TEST").font(.caption2.bold()).padding(.horizontal, 4).background(.quaternary, in: .rect(cornerRadius: 4)) }
                    }
                    Text("\(m.targetKind): \(m.targetValue)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    if let error = m.errorText {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    } else if let name = m.messageName {
                        Text(name).font(.caption.monospaced()).foregroundStyle(.green).textSelection(.enabled)
                    }
                    Text(m.sentAt, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Sent log")
    }
}
