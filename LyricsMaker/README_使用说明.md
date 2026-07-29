# 歌词制作器 LyricsMaker

上传歌曲，AI 自动识别生成带时间轴的歌词文件（LRC / JSON）。

## 快速启动

### macOS / Linux

```bash
cd LyricsMaker
./start.sh
```

浏览器会自动打开 http://localhost:5000

### 手动启动

```bash
# 1. 安装依赖（首次）
pip3 install openai-whisper flask

# 2. 启动服务
python3 app.py

# 3. 打开浏览器访问 http://localhost:5000
```

## 使用方法

1. 在网页上传歌曲文件（支持 MP3/WAV/FLAC/M4A/AAC/OGG 等）
2. 选择识别模型和语言
3. 点击「开始识别」
4. 等待 AI 处理完成
5. 下载 `.lrc` 或 `.json` 歌词文件

## 模型选择

| 模型 | 速度 | 准确度 | 推荐场景 |
|------|------|--------|----------|
| tiny | 最快 | 低 | 快速预览 |
| base | 快 | 中 | 日常使用（推荐） |
| small | 中等 | 中高 | 需要较好准确度 |
| medium | 慢 | 高 | 高质量需求 |
| large | 很慢 | 最高 | 专业用途 |

## 输出格式

- **LRC**: 标准歌词格式，大多数音乐播放器通用
- **JSON**: 兼容民谣棠歌词助手的 LyricLine 模型格式

## 系统要求

- Python 3.8+
- ffmpeg（音频解码）
- 至少 2GB 可用内存（base 模型）
