// AddEntryView.swift
// 民谣开放麦 - 录入 / 编辑一条排麦记录
//
// 录入模式支持「保存并继续」，方便服务员一桌多首、连续多桌快速录入。

import SwiftUI

struct AddEntryView: View {
    @EnvironmentObject var store: OpenMicStore
    @Environment(\.dismiss) private var dismiss

    /// 传入非 nil 表示编辑模式
    let editing: PerformanceEntry?

    @State private var tableNumber: String = ""
    @State private var songName: String = ""
    @State private var justAddedHint: String? = nil
    @State private var showDeleteConfirm = false

    @FocusState private var focusedField: Field?
    private enum Field { case table, song }

    private var isEditing: Bool { editing != nil }

    private var canSave: Bool {
        !songName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("点歌信息") {
                    TextField("桌号（如 8 / A3 / 包间1）", text: $tableNumber)
                        .focused($focusedField, equals: .table)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .song }

                    TextField("歌名", text: $songName)
                        .focused($focusedField, equals: .song)
                        .submitLabel(isEditing ? .done : .next)
                        .onSubmit { if !isEditing { saveAndContinue() } else { saveAndClose() } }
                }

                // 编辑模式：删除按钮（列表右滑已不提供删除，统一在此删除）
                if let e = editing {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            HStack {
                                Spacer()
                                Label("删除这条排麦", systemImage: "trash")
                                Spacer()
                            }
                        }
                    }
                    .confirmationDialog("确定删除「桌\(e.tableNumber.isEmpty ? "—" : e.tableNumber) · \(e.songName)」？",
                                        isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                        Button("删除", role: .destructive) {
                            store.delete(e)
                            dismiss()
                        }
                        Button("取消", role: .cancel) {}
                    }
                }

                if let hint = justAddedHint {
                    Section {
                        Label(hint, systemImage: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.subheadline)
                    }
                }

                if !isEditing {
                    Section {
                        Text("提示：「保存并继续」会保留桌号、清空歌名，方便同桌连续点多首歌。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    // 已录入歌曲列表（小字号，最新在前），录入时随时可见
                    if !store.entries.isEmpty {
                        Section("已录入歌曲（\(store.totalCount)）") {
                            ForEach(Array(store.entries.reversed())) { e in
                                HStack(spacing: 8) {
                                    Text("\(store.displayIndex(of: e))")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundColor(.secondary)
                                        .frame(width: 20, alignment: .trailing)
                                    Text("桌\(e.tableNumber.isEmpty ? "—" : e.tableNumber)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.orange)
                                    Text(e.songName)
                                        .font(.caption)
                                        .strikethrough(e.isSung, color: .secondary)
                                        .foregroundColor(e.isSung ? .secondary : .primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if e.isSung {
                                        Image(systemName: "checkmark")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(.green)
                                    }
                                }
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            }
                        }
                    }
                }
            }
            .navigationTitle(isEditing ? "编辑排麦" : "录入排麦")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isEditing ? "取消" : "完成") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isEditing {
                        Button("保存") { saveAndClose() }
                            .disabled(!canSave)
                    } else {
                        Button("保存并继续") { saveAndContinue() }
                            .disabled(!canSave)
                    }
                }
            }
            .onAppear {
                if let e = editing {
                    tableNumber = e.tableNumber
                    songName = e.songName
                } else {
                    // 新增：预填上次桌号，光标定位到歌名以便快速输入
                    tableNumber = store.lastUsedTable
                    focusedField = tableNumber.isEmpty ? .table : .song
                }
            }
        }
    }

    // MARK: - 保存

    private func saveAndContinue() {
        guard canSave else { return }
        store.add(tableNumber: tableNumber, songName: songName)
        justAddedHint = "已添加：桌\(tableNumber.isEmpty ? "—" : tableNumber) · \(songName.trimmingCharacters(in: .whitespacesAndNewlines))"
        // 保留桌号，清空歌名，光标回到歌名继续录入
        songName = ""
        focusedField = .song
    }

    private func saveAndClose() {
        guard canSave else { return }
        if let e = editing {
            store.update(e, tableNumber: tableNumber, songName: songName)
        } else {
            store.add(tableNumber: tableNumber, songName: songName)
        }
        dismiss()
    }
}

#Preview {
    AddEntryView(editing: nil).environmentObject(OpenMicStore())
}
