// TableGroupView.swift
// 民谣开放麦 - 按桌号查看
//
// 把队列按桌号分组，方便服务员核对某桌点了哪些歌、唱到第几首。

import SwiftUI

struct TableGroupView: View {
    @EnvironmentObject var store: OpenMicStore

    var body: some View {
        NavigationStack {
            Group {
                if store.entries.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(store.groupedByTable()) { group in
                            Section {
                                ForEach(group.items) { entry in
                                    HStack(spacing: 10) {
                                        Image(systemName: entry.isSung ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(entry.isSung ? .green : .secondary)
                                        Text(entry.songName)
                                            .strikethrough(entry.isSung, color: .secondary)
                                            .foregroundColor(entry.isSung ? .secondary : .primary)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture { store.toggleSung(entry) }
                                }
                            } header: {
                                HStack {
                                    Text("桌 \(group.tableNumber)")
                                        .font(.subheadline.weight(.bold))
                                    Spacer()
                                    Text("\(group.sungCount)/\(group.totalCount) 已唱")
                                        .font(.caption)
                                        .foregroundColor(group.allSung ? .green : .secondary)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("按桌号")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tablecells")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.6))
            Text("暂无点歌")
                .font(.headline)
            Text("在「排麦队列」录入后，这里按桌号汇总")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    let store = OpenMicStore()
    store.add(tableNumber: "3", songName: "晴天")
    store.add(tableNumber: "3", songName: "稻香")
    store.add(tableNumber: "1", songName: "海阔天空")
    return TableGroupView().environmentObject(store)
}
