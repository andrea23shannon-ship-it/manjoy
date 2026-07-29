// ConnectionView.swift
// iOS端 - 连接状态视图（嵌入主界面顶部）

import SwiftUI

struct ConnectionView: View {
    @EnvironmentObject var client: MultipeerClient
    @State private var showPair = false

    var body: some View {
        HStack(spacing: 10) {
            // 状态图标
            Image(systemName: client.isConnected
                ? "checkmark.circle.fill"
                : client.isSearching ? "antenna.radiowaves.left.and.right" : "wifi.slash")
                .foregroundColor(client.isConnected ? .green : .orange)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(client.statusMessage)
                    .font(.subheadline.weight(.medium))
                if client.isConnected {
                    Text("歌词将实时投影到Mac")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // 店铺配对码
            Button { showPair = true } label: {
                Image(systemName: "key.fill").font(.subheadline)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if !client.isConnected {
                Button(client.isSearching ? "搜索中..." : "连接Mac") {
                    if !client.isSearching {
                        client.startSearching()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(client.isSearching)
            } else {
                Button("断开") {
                    client.disconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.red)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)).shadow(radius: 2))
        .sheet(isPresented: $showPair) {
            PairCodeSheet().environmentObject(client)
        }
    }
}

/// 店铺配对码输入：首次输入一次，本机记住，之后自动重连无需再输
struct PairCodeSheet: View {
    @EnvironmentObject var client: MultipeerClient
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("店铺配对码"),
                    footer: Text("第一次连接时，对着投影 Mac「设置」里显示的配对码输入一次。本机会记住，之后关掉重开都自动重连，无需再输。没有配对码的设备无法连接本店投影。")
                ) {
                    TextField("如 1234", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                }
            }
            .navigationTitle("配对店铺投影")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存并连接") {
                        client.setPairCode(code)
                        if !client.isSearching { client.startSearching() }
                        dismiss()
                    }
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { code = client.pairCode }
        }
    }
}
