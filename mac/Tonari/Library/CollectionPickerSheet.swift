import SwiftUI
import TonariCore

/// Toggles which groups a work belongs to; new groups are made in place.
struct CollectionPickerSheet: View {
    let member: CollectionMember

    @Environment(\.appDatabase) private var database
    @Environment(\.dismiss) private var dismiss
    @State private var collections: [LibraryCollection] = []
    @State private var memberOf: Set<String> = []
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            Text("加入分组").font(.headline).padding(.vertical, 14)
            Divider()
            List(collections) { collection in
                Toggle(collection.name, isOn: Binding(
                    get: { memberOf.contains(collection.id) }, set: { setMembership(collection.id, $0) }
                ))
            }
            .overlay {
                if collections.isEmpty { Text("还没有分组").foregroundStyle(.secondary) }
            }
            Divider()
            HStack {
                TextField("新分组名称", text: $newName).onSubmit(create)
                Button("新建", action: create).disabled(newName.trimmed.isEmpty)
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
        .frame(width: 380, height: 360)
        .onExitCommand { dismiss() }
        .task {
            await database.observe({ [member] db in
                (
                    try LibraryCollection.order(Column("sort_order"), Column("created_at")).fetchAll(db),
                    try {
                        switch member {
                        case .work(let work): try CollectionQueries.collectionIds(containing: work.productId, db)
                        case .video(let video): try CollectionQueries.collectionIds(containingVideo: video.id, db)
                        }
                    }()
                )
            }) {
                collections = $0.0
                memberOf = $0.1
            }
        }
    }

    private func create() {
        guard !newName.trimmed.isEmpty else { return }
        setMembership(try! database.createCollection(named: newName.trimmed), true)
        newName = ""
    }

    private func setMembership(_ collectionId: String, _ isMember: Bool) {
        switch member {
        case .work(let work): try! database.setMembership(work: work.productId, collection: collectionId, member: isMember)
        case .video(let video): try! database.setMembership(video: video.id, collection: collectionId, member: isMember)
        }
    }
}
