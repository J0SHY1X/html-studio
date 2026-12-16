import AppKit
import SwiftUI

struct DesignToolbar: View {
    @ObservedObject var controller: DesignEditorController
    let onInsertComponent: (HTMLComponentKind) -> Void

    @State private var selectedFont = "PingFang SC"
    @State private var selectedSize = 16
    @State private var selectedBlock = "p"
    @State private var pagePalette = false
    @State private var tablePalette = false
    @State private var pageColor = "#FFFFFF"
    @State private var tableColor = "#FFFFFF"
    private let fonts = [
        "PingFang SC",
        "Songti SC",
        "Heiti SC",
        "Kaiti SC",
        "Arial",
        "Helvetica",
        "Times New Roman",
        "Georgia",
        "Menlo"
    ]
    private let sizes = [10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 72]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                textTools(showLabels: true)
                StudioDivider()
                paragraphTools
                StudioDivider()
                insertTools
            }.fixedSize()
            HStack(spacing: 2) {
                textTools(showLabels: false)
                StudioDivider()
                paragraphTools
                StudioDivider()
                insertTools
            }.fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) { textTools(showLabels: true) }
                HStack(spacing: 2) {
                    paragraphTools
                    StudioDivider()
                    insertTools
                }
            }.fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) { textTools(showLabels: false) }
                HStack(spacing: 4) {
                    blockPicker
                    Menu("对齐") {
                        Button("左对齐") { controller.execute("justifyLeft") }
                        Button("居中") { controller.execute("justifyCenter") }
                        Button("右对齐") { controller.execute("justifyRight") }
                        Button("两端对齐") { controller.execute("justifyFull") }
                    }
                    Menu("列表") {
                        Button("项目符号列表") { controller.execute("insertUnorderedList") }
                        Button("编号列表") { controller.execute("insertOrderedList") }
                        Button("减少缩进") { controller.execute("outdent") }
                        Button("增加缩进") { controller.execute("indent") }
                    }
                    StudioDivider()
                    insertTools
                }
            }.fixedSize()
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .disabled(!controller.isReady)
    }

    @ViewBuilder private func textTools(showLabels: Bool) -> some View {
        Picker("字体", selection: $selectedFont) {
            ForEach(fonts, id: \.self) { font in
                Text(["PingFang SC": "苹方", "Songti SC": "宋体", "Heiti SC": "黑体", "Kaiti SC": "楷体"][font] ?? font).tag(font)
            }
        }
        .labelsHidden().frame(width: 111)
        .onChange(of: selectedFont) { controller.execute("fontName", value: $0) }
        .help("字体")
        Picker("字号", selection: $selectedSize) {
            ForEach(sizes, id: \.self) { size in Text("\(size)").tag(size) }
        }
        .labelsHidden().frame(width: 48)
        .onChange(of: selectedSize) { controller.setFontSize($0) }
        .help("字号")
        StudioDivider()
        command("bold", "bold", "粗体")
        command("italic", "italic", "斜体")
        command("underline", "underline", "下划线")
        command("strikeThrough", "strikethrough", "删除线")
        StudioDivider()
        SimpleColorPaletteButton(
            title: "文字颜色", showLabel: showLabels, paletteID: "text",
            colors: EditorColorPalette.text, initialColor: "#111827"
        ) { color in
            if let color { controller.execute("foreColor", value: color) }
        }
        HighlighterTool(controller: controller, showLabel: showLabels)
        command("removeFormat", "eraser", "清除文字格式")
    }

    private var blockPicker: some View {
        Picker("段落", selection: $selectedBlock) {
            Text("正文").tag("p")
            Text("标题 1").tag("h1")
            Text("标题 2").tag("h2")
            Text("标题 3").tag("h3")
            Text("标题 4").tag("h4")
            Text("引用").tag("blockquote")
            Text("预格式文本").tag("pre")
        }
        .labelsHidden().frame(width: 90)
        .onChange(of: selectedBlock) { controller.execute("formatBlock", value: $0) }
        .help("段落和标题样式")
    }

    @ViewBuilder private var paragraphTools: some View {
        blockPicker
        StudioDivider()
        alignmentTools
        StudioDivider()
        listTools
    }

    @ViewBuilder private var alignmentTools: some View {
        command("justifyLeft", "text.alignleft", "左对齐")
        command("justifyCenter", "text.aligncenter", "居中")
        command("justifyRight", "text.alignright", "右对齐")
        command("justifyFull", "text.justify", "两端对齐")
    }

    @ViewBuilder private var listTools: some View {
        command("insertUnorderedList", "list.bullet", "项目符号列表")
        command("insertOrderedList", "list.number", "编号列表")
        command("outdent", "decrease.indent", "减少缩进")
        command("indent", "increase.indent", "增加缩进")
    }

    @ViewBuilder private var insertTools: some View {
        StudioButton("插入链接", icon: "link", iconOnly: true) { onInsertComponent(.link) }
        StudioButton("插入图片", icon: "photo", iconOnly: true) { onInsertComponent(.image) }
        Menu {
            Button("移除链接") { controller.execute("unlink") }
            Button("插入新段落") { controller.execute("insertParagraph") }
            Button("插入分隔线") { controller.execute("insertHorizontalRule") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("更多编辑操作")
        .help("移除链接、插入段落或分隔线")
        .fixedSize()
        StudioDivider()
        pageMenu
            .popover(isPresented: $pagePalette, arrowEdge: .bottom) {
                ColorPalettePanel(title: "页面底色", paletteID: "page-background",
                                  colors: EditorColorPalette.surface, clearTitle: "清除页面底色",
                                  selectedColor: $pageColor, onApply: controller.setPageBackgroundColor)
            }
        tableMenu
            .popover(isPresented: $tablePalette, arrowEdge: .bottom) {
                ColorPalettePanel(title: "表格底色", paletteID: "table-background",
                                  colors: EditorColorPalette.surface, clearTitle: "清除表格底色",
                                  selectedColor: $tableColor, onApply: controller.setTableBackgroundColor)
            }
    }

    private var pageMenu: some View {
        Menu {
            Button("复制当前页到后面") {
                controller.pageAction(.duplicateCurrent)
            }
            Button("在当前页后新增空白页") {
                controller.pageAction(.insertBlankAfter)
            }
            Button("从光标处拆分为两页") {
                controller.pageAction(.splitCurrent)
            }

            Divider()

            Button("设置页面底色…") { pagePalette = true }
            Button("清除页面底色") {
                controller.setPageBackgroundColor(nil)
            }
        } label: {
            Label("页面", systemImage: "doc.on.doc")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("复制、新增、拆分页面或清除页面底色")
    }

    private var tableMenu: some View {
        Menu {
            Button("插入 2 × 2 表格") {
                controller.insertTable(rows: 2, columns: 2)
            }
            Button("插入 3 × 3 表格") {
                controller.insertTable(rows: 3, columns: 3)
            }
            Button("插入 4 × 4 表格") {
                controller.insertTable(rows: 4, columns: 4)
            }

            Divider()

            Button("设置表格底色…") { tablePalette = true }
            Button("清除表格底色") {
                controller.setTableBackgroundColor(nil)
            }

            Divider()

            Button("在上方添加行") {
                controller.tableAction(.addRowBefore)
            }
            Button("在下方添加行") {
                controller.tableAction(.addRowAfter)
            }
            Button("在左侧添加列") {
                controller.tableAction(.addColumnBefore)
            }
            Button("在右侧添加列") {
                controller.tableAction(.addColumnAfter)
            }

            Divider()

            Button("切换首行为表头") {
                controller.tableAction(.toggleHeader)
            }
            Button("删除当前行") {
                controller.tableAction(.deleteRow)
            }
            Button("删除当前列") {
                controller.tableAction(.deleteColumn)
            }
            Button("删除整个表格", role: .destructive) {
                controller.tableAction(.deleteTable)
            }
        } label: {
            Label("表格", systemImage: "tablecells")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func command(_ name: String, _ icon: String, _ title: String) -> some View {
        StudioButton(title, icon: icon, iconOnly: true) { controller.execute(name) }
    }
}

private struct HighlighterTool: View {
    @ObservedObject var controller: DesignEditorController
    let showLabel: Bool

    var body: some View {
        HStack(spacing: 0) {
            StudioButton(controller.highlighterColor == nil ? "擦除高亮" : "荧光笔",
                         icon: controller.highlighterColor == nil ? "eraser.fill" : "highlighter",
                         iconOnly: !showLabel, selected: controller.isHighlighterActive,
                         help: controller.isHighlighterActive ? "结束荧光笔涂刷" : "开始荧光笔涂刷") {
                controller.toggleHighlighter()
            }
            Menu {
                ForEach(EditorColorPalette.highlighters) { color in
                    Button {
                        controller.selectHighlighter(color.hex)
                    } label: {
                        Label(color.name, systemImage: "circle.fill")
                    }
                }
                Divider()
                Button {
                    controller.selectHighlighter(nil)
                } label: {
                    Label("取消颜色（擦除高亮）", systemImage: "eraser")
                }
            } label: {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(hexString: controller.highlighterColor ?? "") ?? .clear)
                    .frame(width: 12, height: 12)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("选择六色荧光笔或擦除模式")
            .accessibilityLabel("荧光笔颜色")
        }
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(Color.secondary.opacity(0.35))
        )
    }
}
