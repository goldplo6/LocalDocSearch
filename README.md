# LocalDocSearch

> Windows 和 Linux 离线全文搜索。只读扫描你选的文件夹，定位命中位置，零索引。

**零索引，搜完即走。** 每次按需读取当前文件，无需预先建库。LocalDocSearch 不写入原文档，也不保存索引、文档正文、搜索词或命中结果。桌面版会在本机记住搜索目录和偏好，命令行模式不读取或写入应用设置。

支持 TXT、MD、LOG、CSV、DOCX、XLSX、PPTX 和文字型 PDF。

## 技术与性能

Windows 桌面端使用 **Avalonia UI**，Windows 和 Linux 的 CLI 共用 **C# / .NET 10** 搜索核心。Office 文档通过 **Open XML SDK** 读取，PDF 通过 **PdfPig** 提取文字，搜索时无需启动 Office 或 PDF 阅读器。

- **选目录就能搜**：跳过预建索引，按块读取文本和 CSV；文本扫描复用字符缓冲区，CSV 批量处理连续字段内容。
- **按文档结构优化**：Excel 按单元格、Word 按段落或表格行处理；多关键词搜索可先跳过不含候选词的长文本片段。单个文件处理完成后即可输出命中，不必等整个目录扫完。

**实测：普通 CSV 样本的无命中搜索从 114.6 ms 降到 39.5 ms，耗时约少 66%。** 在 Windows 发布包 rc.11 → rc.12 的 45 场景对照中，完整搜索流程的无命中耗时还显示：带引号字段、跨缓冲块字段的 CSV 样本分别减少约 55% 和 28%，8 万单元格的 XLSX 样本减少约 24%–25%，DOCX 表格样本减少约 30%。每版每场景取 6 次计时的中位数，比较的是本项目优化前后的版本。

## 桌面使用

1. 解压 Windows 自包含运行包，打开 `DocSearch.exe`。运行包自带 .NET 运行时。
2. 选择文件夹和文件格式，输入关键词并添加，用 AND／OR 组合条件后开始搜索。
3. 复杂条件进入“高级搜索”：逻辑搜索支持可视化分组和 `西瓜 AND (苹果 OR 荔枝)`；正则匹配可输入 `PRJ-\d{4}`。
4. 展开结果查看命中位置，使用只读文字预览核对内容，也可打开原文件或所在目录。搜索过程中可暂停、继续或停止。

AND／OR 判断同一文件内是否满足条件。默认按 Unicode 读取文本，可在设置中选择 GB18030 兼容模式。

## Windows 命令行

在解压后的 Windows 运行包目录用 PowerShell 执行，把 `C:\资料\项目 A` 换成要搜索的文件夹：

```powershell
.\DocSearch.exe --cli --root 'C:\资料\项目 A' --query '西瓜 AND (苹果 OR 荔枝)'
$LASTEXITCODE
```

## Linux 命令行

Linux x64 自包含包自带 .NET 运行时。解压后在终端运行，`--root` 可以指向绝对路径或当前工作目录下的相对路径。

```bash
tar -xzf LocalDocSearch-linux-x64.tar.gz
cd LocalDocSearch-linux-x64
./docsearch --root "$HOME/项目资料" --query '发布 AND (回滚 OR 检查清单)'
```

Linux 版也接受 `--cli`。日常查日志时可以运行 `./docsearch --root ./logs --query 'ERROR AND (timeout OR retry)'`。保留解压后的整个目录，便可从其他工作目录通过 `docsearch` 的绝对路径调用它。

## MCP 服务

MCP 服务通过本机 **stdio** 与支持 MCP 的客户端通信，不开放网络端口。它只提供只读工具 `search_documents(root, query)`，复用相同的搜索核心，返回搜索状态、统计、绝对路径和命中位置，不返回匹配正文。服务本身不写入所选目录，也不连接网络；MCP 客户端仍会收到查询参数与结果，是否转发给云端模型取决于客户端配置和所用模型。

从 [GitHub Releases](https://github.com/goldplo6/LocalDocSearch/releases) 下载对应平台的 MCP 自包含包并解压。需要自行编译时，在仓库根目录运行对应命令：

```powershell
dotnet publish src/LocalDocSearch.Mcp -c Release -r win-x64 --self-contained true -o ./artifacts/localdocsearch-mcp
```

```bash
dotnet publish src/LocalDocSearch.Mcp -c Release -r linux-x64 --self-contained true -o ./artifacts/localdocsearch-mcp
```

在 MCP 客户端的服务器配置中将 `command` 指向发布出的程序（Windows 为 `localdocsearch-mcp.exe`，Linux 为 `localdocsearch-mcp`），不需要额外参数。Claude Desktop 配置示例：

```json
{
  "mcpServers": {
    "localdocsearch": {
      "command": "C:\\绝对路径\\artifacts\\localdocsearch-mcp\\localdocsearch-mcp.exe"
    }
  }
}
```

重启客户端后即可调用 `search_documents`。把 `root` 限定为需要搜索的目录；MCP 服务会递归读取其中支持的文件格式。

## 两端共用的查询和输出

CLI 递归扫描支持的文件格式，默认忽略大小写，使用严格 Unicode。查询支持关键词、`AND`／`OR` 和括号，含空格的关键词用双引号括起，例如 `'"项目 A" AND 预算'`。

标准输出为 JSON Lines，每个命中文件一行。`path` 是绝对路径，`matches` 包含每次命中的来源位置。文本的 `line`、`column` 从 1 开始，列按 UTF-16 代码单元计数。其他格式用 `kind` 和对应的页码、段落或单元格字段。PowerShell 可以用 `ForEach-Object { $_ | ConvertFrom-Json }` 逐行读取结果。诊断输出到 stderr。

| 退出码 | 含义 |
|---|---|
| `0` | 搜索完成且有命中 |
| `1` | 搜索完成但无命中 |
| `2` | 参数无效、读取失败、提取警告或达到扫描上限 |
| `130` | 用户中断 |

Windows 用 `--cli --help`、Linux 用 `--help` 查看用法。

## 从源码运行

在 Linux 上安装与 `global.json` 匹配的 .NET SDK，在仓库根目录执行：

```bash
dotnet restore src/LocalDocSearch.Cli --locked-mode
dotnet run --project src/LocalDocSearch.Cli -c Release --no-restore -- \
  --root ./docs --query '索引'
```

在 Linux x64 上运行 `bash scripts/release-linux.sh` 可以生成自包含压缩包和 SHA-256 校验文件。默认输出到 `artifacts/releases/LocalDocSearch-linux-x64/`，也可以通过脚本的第一个参数指定输出根目录。

在 Windows 上安装 PowerShell 7，在仓库根目录执行：

```powershell
./scripts/bootstrap-sdk.ps1
./scripts/dev.ps1 -Action Run -Locked
```

已有匹配 `global.json` 的 .NET SDK 时，也可直接运行：

```powershell
dotnet restore LocalDocSearch.slnx --locked-mode
dotnet run --project src/LocalDocSearch.Desktop -c Release --no-restore
```

AI 助手使用步骤见 [DocSearch skill](skills/docsearch/SKILL.md)。项目使用 [MIT 许可证](LICENSE)，依赖声明见 [第三方许可证](THIRD-PARTY-NOTICES.md)。

## 适用范围与取舍

零索引意味着每次搜索都重新读取所选范围；反复搜索同一大目录时，已有索引的工具可能更快。上面的实测使用合成文档，未清空系统文件缓存，不代表冷启动或其他机器的绝对耗时；PDF 未观察到稳定提速，扫描图片和扫描型 PDF 需要先做 OCR。Linux 首版是面向 glibc 的 x64 CLI，精简系统可能需要安装 ICU 等系统库；运行包与源码分开分发。CLI 返回 `2` 或 `130` 时，应结合 stderr 判断原因，stdout 已收到的文件记录不代表整轮扫描结果。
