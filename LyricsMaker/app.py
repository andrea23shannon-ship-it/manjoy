#!/usr/bin/env python3
"""
歌词制作器 - 后端服务 v3
功能：上传歌曲 → 阿里云百炼 DashScope 云端识别（支持歌唱识别）→ DeepSeek AI 歌词校正 → 生成 LRC / JSON
"""

import os
import sys
import json
import uuid
import subprocess
import threading
import re
import time
import urllib.parse
from datetime import datetime
from pathlib import Path

from flask import Flask, request, jsonify, send_from_directory, send_file

app = Flask(__name__)

# ── 配置 ──────────────────────────────────────────
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
UPLOAD_DIR = os.path.join(BASE_DIR, "uploads")
OUTPUT_DIR = os.path.join(BASE_DIR, "output")
LIBRARY_DIR = os.path.join(BASE_DIR, "library")   # 本地歌词库
CONFIG_FILE = os.path.join(BASE_DIR, "config.json")
os.makedirs(UPLOAD_DIR, exist_ok=True)
os.makedirs(OUTPUT_DIR, exist_ok=True)
os.makedirs(LIBRARY_DIR, exist_ok=True)

ALLOWED_EXTENSIONS = {
    "mp3", "wav", "flac", "m4a", "aac", "ogg", "wma", "opus", "mp4", "webm"
}

# 阿里云百炼推荐的非实时语音识别稳定版，支持整首歌曲、时间戳和歌唱识别。
DASHSCOPE_ASR_MODEL = "fun-asr"

tasks = {}

# ── 配置管理 ──────────────────────────────────────
def load_config():
    if os.path.exists(CONFIG_FILE):
        with open(CONFIG_FILE, "r") as f:
            return json.load(f)
    return {}

def save_config(cfg):
    with open(CONFIG_FILE, "w") as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)

# ── 模型缓存 ──────────────────────────────────────
_funasr_model = None
_faster_whisper_model = None
_faster_whisper_size = None
_model_lock = threading.Lock()


def get_funasr_paraformer():
    """懒加载 FunASR Paraformer 模型（带时间戳的中文识别）"""
    global _funasr_model
    with _model_lock:
        if _funasr_model is None:
            from funasr import AutoModel
            print("[FunASR] 加载 Paraformer-zh 模型（带时间戳）...")
            _funasr_model = AutoModel(
                model="iic/speech_paraformer-large-vad-punc_asr_nat-zh-cn-16k-common-vocab8404-pytorch",
                vad_model="iic/speech_fsmn_vad_zh-cn-16k-common-pytorch",
                punc_model="iic/punc_ct-transformer_cn-en-common-vocab471067-large",
                trust_remote_code=True,
            )
            print("[FunASR] Paraformer 模型加载完成")
        return _funasr_model


def get_faster_whisper_model(model_size="medium"):
    """
    懒加载 faster-whisper 模型（CTranslate2 后端，速度是 openai-whisper 的 4 倍）
    Mac CPU 推荐 medium：速度和准确率最佳平衡
    """
    global _faster_whisper_model, _faster_whisper_size
    with _model_lock:
        if _faster_whisper_model is None or _faster_whisper_size != model_size:
            from faster_whisper import WhisperModel

            # Mac（Apple Silicon）没有 CUDA，必须用 CPU + float32
            # 注意：int8 在 CPU 上会严重降低准确率，不要用
            device = "cpu"
            compute_type = "float32"

            try:
                import torch
                if torch.cuda.is_available():
                    device = "cuda"
                    compute_type = "float16"
            except ImportError:
                pass

            print(f"[Whisper] 加载 faster-whisper {model_size} (device={device}, compute={compute_type})...")
            _faster_whisper_model = WhisperModel(
                model_size,
                device=device,
                compute_type=compute_type,
                cpu_threads=os.cpu_count() or 4,  # 充分利用多核
            )
            _faster_whisper_size = model_size
            print(f"[Whisper] 模型加载完成")
        return _faster_whisper_model


# ── 音频预处理 ──────────────────────────────────────
def convert_to_wav(input_path):
    """用 ffmpeg 转为 16kHz 单声道 WAV（FunASR 需要）"""
    output_path = input_path.rsplit(".", 1)[0] + "_16k.wav"
    cmd = [
        "ffmpeg", "-y", "-i", input_path,
        "-ar", "16000", "-ac", "1", "-f", "wav",
        output_path
    ]
    try:
        subprocess.run(cmd, capture_output=True, check=True)
        return output_path
    except Exception as e:
        print(f"[FFmpeg] 转换失败: {e}")
        return input_path


def normalize_audio(input_path):
    """
    用 ffmpeg 对音频做响度归一化 + 高通滤波（去低频噪声），
    提升语音识别对安静/过大音量段落的准确率。
    """
    output_path = input_path.rsplit(".", 1)[0] + "_norm.wav"
    cmd = [
        "ffmpeg", "-y", "-i", input_path,
        "-af", "loudnorm=I=-16:TP=-1.5:LRA=11,highpass=f=80",
        "-ar", "16000", "-ac", "1",
        output_path
    ]
    try:
        subprocess.run(cmd, capture_output=True, check=True, timeout=120)
        if os.path.exists(output_path) and os.path.getsize(output_path) > 0:
            print(f"[Audio] 音频归一化完成: {output_path}")
            return output_path
    except Exception as e:
        print(f"[Audio] 归一化失败: {e}")
    return input_path


def _split_sentence_by_punctuation(text, begin_ms, end_ms, words=None):
    """
    将一个长句按中英文标点符号拆分为多个短句，并均匀分配时间戳。
    如果有词级时间戳(words)则用词的时间，否则按字符比例插值。
    """
    # 分句标点（在这些符号后切分）
    split_chars = set("，。！？、；,.!?;")

    # 如果文本很短（<=15字），不需要再分
    if len(text) <= 15:
        return [{
            "start": round(begin_ms / 1000.0, 2),
            "end": round(end_ms / 1000.0, 2),
            "text": text,
        }]

    # 按标点切分文本
    parts = []
    current = ""
    for ch in text:
        current += ch
        if ch in split_chars:
            stripped = current.strip().rstrip("".join(split_chars)).strip()
            if stripped:
                parts.append(stripped)
            current = ""
    # 最后剩余的文本
    remaining = current.strip()
    if remaining:
        parts.append(remaining)

    if len(parts) <= 1:
        return [{
            "start": round(begin_ms / 1000.0, 2),
            "end": round(end_ms / 1000.0, 2),
            "text": text.strip().rstrip("".join(split_chars)).strip() or text.strip(),
        }]

    # 分配时间戳
    total_duration = end_ms - begin_ms
    if total_duration <= 0:
        total_duration = 1

    # 如果有词级时间戳，尝试用词来精确分配时间
    if words and len(words) > 0:
        # 每个 word 有 begin_time, end_time, text
        # 将 words 按 parts 分组
        results = []
        word_idx = 0
        for part in parts:
            part_begin = None
            part_end = None
            chars_remaining = len(part)
            # 找到该 part 对应的 words
            while word_idx < len(words) and chars_remaining > 0:
                w = words[word_idx]
                w_text = w.get("text", "").strip("，。！？、；,.!?; ")
                if part_begin is None:
                    part_begin = w.get("begin_time", begin_ms)
                part_end = w.get("end_time", end_ms)
                chars_remaining -= max(len(w_text), 1)
                word_idx += 1
            if part_begin is None:
                part_begin = begin_ms
            if part_end is None:
                part_end = end_ms
            results.append({
                "start": round(part_begin / 1000.0, 2),
                "end": round(part_end / 1000.0, 2),
                "text": part,
            })
        return results

    # 没有词级时间戳，按字符数比例分配时间
    total_chars = sum(len(p) for p in parts)
    results = []
    current_ms = begin_ms
    for part in parts:
        ratio = len(part) / total_chars if total_chars > 0 else 1 / len(parts)
        duration = total_duration * ratio
        part_end = current_ms + duration
        results.append({
            "start": round(current_ms / 1000.0, 2),
            "end": round(part_end / 1000.0, 2),
            "text": part,
        })
        current_ms = part_end

    return results


def transcribe_dashscope(filepath, language="zh", update_progress=None, song_title=""):
    """
    阿里云百炼 DashScope 云端语音识别（Fun-ASR 歌唱识别）
    流程：本地文件 → 上传到阿里云 OSS → Transcription API (fun-asr) → 解析结果
    """
    if update_progress:
        update_progress("准备云端识别...")

    config = load_config()
    dashscope_key = config.get("dashscope_api_key", "")
    if not dashscope_key:
        raise ValueError("未配置阿里云百炼 API Key，请在设置中填写")

    abs_path = os.path.abspath(filepath)
    print(f"[DashScope] 本地文件: {abs_path}, 大小: {os.path.getsize(abs_path)} bytes")

    # 转为 WAV 16kHz 单声道（提高兼容性）
    if update_progress:
        update_progress("转换音频格式...")
    wav_path = abs_path.rsplit(".", 1)[0] + "_ds.wav"
    try:
        subprocess.run(
            ["ffmpeg", "-y", "-i", abs_path, "-ar", "16000", "-ac", "1",
             "-sample_fmt", "s16", "-f", "wav", wav_path],
            capture_output=True, check=True, timeout=120,
        )
        print(f"[DashScope] 已转换为 WAV 16kHz: {wav_path}")
    except Exception as e:
        print(f"[DashScope] WAV 转换失败: {e}，使用原始文件")
        wav_path = abs_path

    try:
        import dashscope
        from dashscope.audio.asr import Transcription
        from dashscope.utils.oss_utils import OssUtils
        from http import HTTPStatus
    except ImportError:
        raise ImportError("请安装 dashscope SDK: pip install dashscope --break-system-packages")

    dashscope.api_key = dashscope_key

    # 语言映射
    lang_map = {"zh": "zh", "en": "en", "ja": "ja", "ko": "ko", "yue": "zh", "auto": "zh"}
    lang_hint = lang_map.get(language, "zh")

    # ── 第一步：上传文件到阿里云 OSS ──
    if update_progress:
        update_progress("上传音频到阿里云 OSS...")

    print(f"[DashScope] 通过 OssUtils 上传文件到 OSS...")
    try:
        oss_url, upload_cert = OssUtils.upload(
            model=DASHSCOPE_ASR_MODEL,
            file_path=wav_path,
            api_key=dashscope_key,
        )
        print(f"[DashScope] OSS 上传成功: {oss_url}")
    except Exception as e:
        print(f"[DashScope] OSS 上传失败: {e}")
        import traceback
        traceback.print_exc()
        raise Exception(f"音频上传到云端失败: {e}")

    # ── 第二步：提交高精度转写任务 ──
    if update_progress:
        update_progress("阿里云 Fun-ASR 正在识别整首歌词...")

    print(f"[DashScope] 提交 Transcription 任务: model={DASHSCOPE_ASR_MODEL}, oss_url={oss_url}")
    task_response = Transcription.async_call(
        model=DASHSCOPE_ASR_MODEL,
        file_urls=[oss_url],
        language_hints=[lang_hint],
        headers={"X-DashScope-OssResourceResolve": "enable"},
    )

    if not task_response or not task_response.output:
        raise Exception(f"提交识别任务失败: {task_response}")

    ds_task_id = task_response.output.task_id
    print(f"[DashScope] 任务已提交: {ds_task_id}")

    if update_progress:
        update_progress("云端高精度识别中（约 10-30 秒）...")

    # ── 第三步：等待结果 ──
    transcribe_response = Transcription.wait(task=ds_task_id)
    print(f"[DashScope] Transcription 状态: {transcribe_response.status_code}")

    if transcribe_response.status_code != HTTPStatus.OK:
        error_msg = getattr(transcribe_response, 'message', str(transcribe_response))
        raise Exception(f"识别失败: {error_msg}")

    # ── 第四步：解析结果 ──
    results = transcribe_response.output.get("results", [])
    segments = []

    for idx, result in enumerate(results):
        status = result.get("subtask_status", "UNKNOWN")
        if status != "SUCCEEDED":
            print(f"[DashScope] 子任务 {idx} 失败: {status} - {result.get('message', '')}")
            continue

        transcription_url = result.get("transcription_url", "")
        if not transcription_url:
            continue

        # 下载转写结果（用 requests 库，比 urllib 可靠）
        print(f"[DashScope] 下载转写结果: {transcription_url[:100]}...")
        import requests as req_lib
        try:
            dl_resp = req_lib.get(transcription_url, timeout=30)
            trans_data = dl_resp.json()
        except Exception:
            # 备选：用 curl
            dl_proc = subprocess.run(
                ["curl", "-s", "-S", "--max-time", "30", transcription_url],
                capture_output=True, text=True, timeout=40,
            )
            if dl_proc.returncode != 0 or not dl_proc.stdout:
                print(f"[DashScope] 下载转写结果失败")
                continue
            trans_data = json.loads(dl_proc.stdout)

        for transcript in trans_data.get("transcripts", []):
            full_text = transcript.get('text', '')
            print(f"[DashScope] 全文: {full_text[:200]}...")
            for sent in transcript.get("sentences", []):
                text = sent.get("text", "").strip()
                if not text:
                    continue
                begin_ms = sent.get("begin_time", 0)
                end_ms = sent.get("end_time", 0)
                words = sent.get("words", [])

                # 按标点符号二次分句（逗号、句号、问号、感叹号等）
                sub_sentences = _split_sentence_by_punctuation(
                    text, begin_ms, end_ms, words
                )
                segments.extend(sub_sentences)

    # 清理临时 WAV 文件
    if wav_path != abs_path and os.path.exists(wav_path):
        try:
            os.remove(wav_path)
        except:
            pass

    detected_lang = language or "zh"
    print(f"[DashScope] 识别完成: {len(segments)} 段")
    if not segments:
        raise Exception("云端识别未返回任何结果，请检查音频文件是否包含人声")
    return segments, detected_lang


def separate_vocals(input_path, update_progress=None):
    """
    用 Demucs AI 模型分离人声（去伴奏），大幅提升歌词识别准确率。
    返回纯人声音频文件路径；如果分离失败则返回原文件。
    """
    if update_progress:
        update_progress("AI 正在分离人声（去除伴奏）...")

    output_dir = os.path.join(BASE_DIR, "temp_demucs")
    os.makedirs(output_dir, exist_ok=True)

    stem = Path(input_path).stem

    cmd = [
        sys.executable, "-m", "demucs",
        "--two-stems", "vocals",   # 只分离人声 vs 伴奏，速度更快
        "-n", "htdemucs",          # 使用 htdemucs 模型（质量最优）
        "-o", output_dir,
        "--filename", "{stem}_{track}.{ext}",
        input_path
    ]

    try:
        print(f"[Demucs] 开始分离人声: {input_path}")
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
        if result.returncode != 0:
            print(f"[Demucs] 分离失败 (exit {result.returncode}): {result.stderr[-500:]}")
            return input_path

        # 查找分离后的人声文件
        vocals_path = os.path.join(output_dir, "htdemucs", f"{stem}_vocals.wav")
        if not os.path.exists(vocals_path):
            # 尝试默认目录结构
            alt_path = os.path.join(output_dir, "htdemucs", stem, "vocals.wav")
            if os.path.exists(alt_path):
                vocals_path = alt_path

        if os.path.exists(vocals_path):
            print(f"[Demucs] 人声分离完成: {vocals_path}")
            if update_progress:
                update_progress("人声分离完成，准备识别...")
            return vocals_path
        else:
            # 搜索可能的输出文件
            import glob
            found = glob.glob(os.path.join(output_dir, "**", "*vocal*"), recursive=True)
            if found:
                print(f"[Demucs] 找到人声文件: {found[0]}")
                if update_progress:
                    update_progress("人声分离完成，准备识别...")
                return found[0]
            print(f"[Demucs] 未找到分离后的人声文件，使用原文件")
            return input_path

    except subprocess.TimeoutExpired:
        print("[Demucs] 人声分离超时（>10分钟）")
        if update_progress:
            update_progress("人声分离超时，使用原始音频继续...")
        return input_path
    except Exception as e:
        print(f"[Demucs] 分离出错: {e}")
        if update_progress:
            update_progress("人声分离失败，使用原始音频继续...")
        return input_path


# ── DeepSeek LLM 歌词校正 ──────────────────────────
def correct_lyrics_with_llm(raw_text, language="zh", api_key=None, api_url=None, song_title=""):
    """
    用 DeepSeek / OpenAI 兼容 API 校正歌词
    返回校正后的文本行列表
    """
    if not api_key:
        return None

    if not api_url:
        api_url = "https://api.deepseek.com/v1/chat/completions"

    import urllib.request
    import urllib.error

    lang_hint = {
        "zh": "中文普通话",
        "yue": "粤语/广东话",
        "en": "英语",
        "ja": "日语",
        "ko": "韩语",
    }.get(language, "中文")

    title_hint = f"歌曲名为「{song_title}」，" if song_title else ""

    prompt = f"""你是一位专业的歌词校对专家。以下是 AI 语音识别从一首{lang_hint}歌曲中识别出的歌词原文，可能包含识别错误。{title_hint}请你根据歌曲上下文修正。

请你：
1. 根据歌曲上下文、韵律、押韵规律修正识别错误的字词
2. 如果能识别出这首歌，请参考原曲歌词校正（但不要凭空补充原文没有的内容）
3. 合理分行（每行一句歌词，不要太长，通常一行对应一个乐句）
4. 保持原有的行顺序，不要添加或删除完整段落
5. 如果是粤语歌，请使用正确的粤语用字（例如"嘅"不是"既"，"咗"不是"左"，"嚟"不是"离"）
6. 去掉明显的语气词重复、识别噪声（如"嗯嗯嗯"等）
7. 只输出校正后的歌词，每行一句，不要加任何说明或标注

AI识别原文：
{raw_text}

校正后的歌词："""

    # 读取用户配置的模型名称，默认使用 deepseek-reasoner（推理模式，更准确）
    config = load_config()
    model_name = config.get("llm_model", "deepseek-reasoner")

    # deepseek-reasoner 不支持 temperature 和 system message
    if "reasoner" in model_name:
        body = json.dumps({
            "model": model_name,
            "messages": [
                {"role": "user", "content": prompt}
            ],
            "max_tokens": 8000,
        }).encode("utf-8")
    else:
        body = json.dumps({
            "model": model_name,
            "messages": [
                {"role": "system", "content": "你是歌词校对专家，精通中文普通话和粤语歌词。你能根据歌曲标题和上下文识别出大部分流行歌曲，并参考原曲歌词进行校正。"},
                {"role": "user", "content": prompt}
            ],
            "temperature": 0.3,
            "max_tokens": 4000,
        }).encode("utf-8")

    req = urllib.request.Request(
        api_url,
        data=body,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
    )

    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            content = data["choices"][0]["message"]["content"].strip()
            # 按行分割，过滤空行
            lines = [l.strip() for l in content.split("\n") if l.strip()]
            print(f"[LLM] 模型 {model_name} 返回 {len(lines)} 行")
            return lines
    except Exception as e:
        print(f"[LLM] 校正失败 (model={model_name}): {e}")
        return None


# ── 识别引擎 ──────────────────────────────────────

def transcribe_funasr(filepath, language="zh", update_progress=None):
    """FunASR Paraformer 识别（带时间戳，中文最优）"""
    if update_progress:
        update_progress("正在转换音频格式...")

    wav_path = convert_to_wav(filepath)

    if update_progress:
        update_progress("正在加载 FunASR 模型（首次需下载）...")

    model = get_funasr_paraformer()

    if update_progress:
        update_progress("FunASR 正在识别歌词...")

    result = model.generate(input=wav_path, batch_size_s=300)

    # 清理临时 wav
    if wav_path != filepath and os.path.exists(wav_path):
        os.remove(wav_path)

    if not result or len(result) == 0:
        return [], "zh"

    # 解析 FunASR 输出
    segments = []
    for item in result:
        text = item.get("text", "")
        timestamp = item.get("timestamp", [])
        sentence_info = item.get("sentence_info", [])

        if sentence_info:
            # 有句子级时间戳
            for sent in sentence_info:
                seg_text = sent.get("text", "").strip()
                start_ms = sent.get("start", 0)
                end_ms = sent.get("end", 0)
                if seg_text:
                    segments.append({
                        "start": start_ms / 1000.0,
                        "end": end_ms / 1000.0,
                        "text": seg_text,
                    })
        elif timestamp and text:
            # 有词级时间戳，按标点分句
            chars = list(text)
            # 简单按标点分句
            current_text = ""
            current_start = timestamp[0][0] / 1000.0 if timestamp else 0
            last_end = current_start

            for i, char in enumerate(chars):
                current_text += char
                if i < len(timestamp):
                    last_end = timestamp[i][1] / 1000.0

                # 遇到标点或累积够长就分句
                if char in "，。！？、；：,.!?;:" or (len(current_text) >= 20 and char in " "):
                    if current_text.strip():
                        segments.append({
                            "start": current_start,
                            "end": last_end,
                            "text": current_text.strip().rstrip("，。！？、；：,.!?;:"),
                        })
                    current_text = ""
                    current_start = last_end

            # 最后剩余的文本
            if current_text.strip():
                segments.append({
                    "start": current_start,
                    "end": last_end,
                    "text": current_text.strip(),
                })
        elif text:
            # 没有时间戳，整段作为一个 segment
            segments.append({
                "start": 0,
                "end": 0,
                "text": text.strip(),
            })

    return segments, language or "zh"


def transcribe_whisper(filepath, model_name="medium", language=None, update_progress=None, song_title=""):
    """
    faster-whisper 识别（CTranslate2 后端，速度快 4 倍，准确率同级）
    """
    if update_progress:
        update_progress(f"正在加载 Whisper {model_name} 模型（首次需下载）...")

    model = get_faster_whisper_model(model_name)

    if update_progress:
        update_progress(f"Whisper {model_name} 正在识别歌词...")

    # 构建 initial_prompt：引导模型理解这是歌词
    lang_map = {"zh": "中文", "yue": "粤语", "en": "English", "ja": "日本語", "ko": "한국어"}
    lang_name = lang_map.get(language, "")
    if song_title:
        initial_prompt = f"以下是歌曲「{song_title}」的{lang_name}歌词。"
    else:
        initial_prompt = f"以下是一首{lang_name}歌曲的歌词。"

    # 语言映射（粤语 → zh，faster-whisper 不支持 yue）
    whisper_lang = language
    if language == "yue":
        whisper_lang = "zh"
    if language == "auto" or not language:
        whisper_lang = None

    try:
        segments_gen, info = model.transcribe(
            filepath,
            language=whisper_lang,
            task="transcribe",
            beam_size=3,                          # 束搜索（CPU 上 3 是速度/准确率最佳平衡）
            initial_prompt=initial_prompt,         # 歌曲标题引导
            condition_on_previous_text=False,      # 防止歌词幻觉重复
            vad_filter=True,                       # VAD 过滤纯伴奏/静音段
            vad_parameters=dict(
                min_silence_duration_ms=500,        # 静音段判定
                speech_pad_ms=300,                 # 语音段前后留白
            ),
            word_timestamps=True,                  # 词级时间戳
        )

        detected_lang = info.language if info else "unknown"
        print(f"[Whisper] 检测语言: {detected_lang}, 概率: {info.language_probability:.2f}")

        parsed = []
        for seg in segments_gen:
            text = seg.text.strip()
            if text:
                parsed.append({
                    "start": round(seg.start, 2),
                    "end": round(seg.end, 2),
                    "text": text,
                })

        print(f"[Whisper] 识别完成: {len(parsed)} 段")
        return parsed, detected_lang

    except Exception as e:
        print(f"[Whisper] 识别出错: {e}")
        import traceback
        traceback.print_exc()
        return [], language or "unknown"


# ── 核心任务 ──────────────────────────────────────

def allowed_file(filename):
    return "." in filename and filename.rsplit(".", 1)[1].lower() in ALLOWED_EXTENSIONS


def format_time_lrc(seconds):
    mins = int(seconds // 60)
    secs = seconds % 60
    return f"[{mins:02d}:{secs:05.2f}]"


def segments_to_lrc(segments, title="", artist="", engine="FunASR"):
    lines = []
    if title:
        lines.append(f"[ti:{title}]")
    if artist:
        lines.append(f"[ar:{artist}]")
    lines.append(f"[by:LyricsMaker ({engine} + DeepSeek AI)]")
    lines.append(f"[tool:歌词制作器 v3]")
    lines.append("")

    for seg in segments:
        time_tag = format_time_lrc(seg["start"])
        text = seg["text"].strip()
        if text:
            lines.append(f"{time_tag}{text}")

    return "\n".join(lines)


def segments_to_json(segments, title="", artist="", engine="FunASR"):
    lyrics = []
    for seg in segments:
        text = seg["text"].strip()
        if text:
            lyrics.append({
                "id": str(uuid.uuid4()),
                "time": round(seg["start"], 2),
                "text": text,
                "translation": None
            })

    return {
        "song": {
            "title": title,
            "artist": artist,
            "album": None,
            "duration": round(segments[-1]["end"], 2) if segments else 0
        },
        "lyrics": lyrics,
        "meta": {
            "generator": f"LyricsMaker ({engine} + DeepSeek AI)",
            "created": datetime.now().isoformat(),
        }
    }


def run_transcription(task_id, filepath, engine, model_name, language, use_llm, use_vocal_sep=True):
    """后台执行：人声分离 + 语音识别 + 可选 LLM 校正"""
    vocals_path = None
    try:
        tasks[task_id]["status"] = "processing"

        def update_progress(msg):
            tasks[task_id]["progress"] = msg

        # 提取歌曲标题（用于引导识别 + LLM 校正）
        filename = tasks[task_id].get("filename", "")
        title = Path(filename).stem if filename else "Unknown"

        # ── 第零步：AI 人声分离（去伴奏）──
        # DashScope 云端识别自带歌唱模式，不需要本地人声分离
        audio_path = filepath
        if use_vocal_sep and engine != "dashscope":
            vocals_path = separate_vocals(filepath, update_progress=update_progress)
            if vocals_path != filepath:
                audio_path = vocals_path
                print(f"[Pipeline] 使用分离后的人声: {audio_path}")
            else:
                print("[Pipeline] 人声分离未生效，使用原始音频")

        # ── 第一步：语音识别 ──
        if engine == "dashscope":
            # 阿里云百炼云端识别（fun-asr，专门支持歌唱识别）
            # 注意：DashScope 云端识别自带降噪能力，不需要本地人声分离
            segments, detected_lang = transcribe_dashscope(
                audio_path, language=language,
                update_progress=update_progress, song_title=title,
            )
            engine_name = "阿里云百炼 (fun-asr)"
        elif engine == "funasr":
            segments, detected_lang = transcribe_funasr(
                audio_path, language=language, update_progress=update_progress
            )
            engine_name = "FunASR"
        else:
            segments, detected_lang = transcribe_whisper(
                audio_path, model_name=model_name, language=language,
                update_progress=update_progress, song_title=title,
            )
            engine_name = f"Whisper ({model_name})"

        if not segments:
            tasks[task_id]["status"] = "error"
            tasks[task_id]["error"] = "未能识别出任何歌词，请检查音频文件是否包含人声"
            return

        # ── 第二步：LLM 校正（可选）──
        llm_used = False
        if use_llm:
            config = load_config()
            api_key = config.get("deepseek_api_key", "")
            api_url = config.get("llm_api_url", "https://api.deepseek.com/v1/chat/completions")

            if api_key:
                update_progress("DeepSeek AI 正在校正歌词...")
                raw_text = "\n".join(seg["text"] for seg in segments)
                corrected_lines = correct_lyrics_with_llm(
                    raw_text, language=language or detected_lang,
                    api_key=api_key, api_url=api_url,
                    song_title=title,
                )

                if corrected_lines and len(corrected_lines) > 0:
                    # 将校正后的文本重新分配到时间戳上
                    new_segments = []
                    # 策略：均匀分配原始时间戳给校正后的行
                    if len(corrected_lines) <= len(segments):
                        # 校正行数 <= 原始行数：直接对应
                        for i, line in enumerate(corrected_lines):
                            if i < len(segments):
                                new_segments.append({
                                    "start": segments[i]["start"],
                                    "end": segments[i]["end"],
                                    "text": line,
                                })
                            else:
                                # 超出原始段数，使用最后一个时间戳
                                new_segments.append({
                                    "start": segments[-1]["end"],
                                    "end": segments[-1]["end"] + 3,
                                    "text": line,
                                })
                    else:
                        # 校正行数 > 原始行数：插值分配时间
                        total_start = segments[0]["start"]
                        total_end = segments[-1]["end"]
                        total_dur = total_end - total_start
                        n = len(corrected_lines)
                        for i, line in enumerate(corrected_lines):
                            seg_start = total_start + (total_dur * i / n)
                            seg_end = total_start + (total_dur * (i + 1) / n)
                            new_segments.append({
                                "start": round(seg_start, 2),
                                "end": round(seg_end, 2),
                                "text": line,
                            })

                    segments = new_segments
                    llm_used = True
                    print(f"[LLM] 校正完成，{len(corrected_lines)} 行")
                else:
                    print("[LLM] 校正返回为空，使用原始识别结果")
            else:
                print("[LLM] 未配置 API Key，跳过校正")

        # ── 第三步：生成文件 ──
        update_progress("正在生成歌词文件...")

        lrc_content = segments_to_lrc(segments, title=title, engine=engine_name)
        lrc_filename = f"{task_id}.lrc"
        with open(os.path.join(OUTPUT_DIR, lrc_filename), "w", encoding="utf-8") as f:
            f.write(lrc_content)

        json_data = segments_to_json(segments, title=title, engine=engine_name)
        json_filename = f"{task_id}.json"
        with open(os.path.join(OUTPUT_DIR, json_filename), "w", encoding="utf-8") as f:
            json.dump(json_data, f, ensure_ascii=False, indent=2)

        # ── 完成（歌词留在 output 目录，用户手动添加到歌词库）──
        tasks[task_id]["status"] = "completed"
        tasks[task_id]["progress"] = "完成"
        tasks[task_id]["result"] = {
            "segments": [
                {"start": s["start"], "end": s["end"], "text": s["text"]}
                for s in segments if s["text"].strip()
            ],
            "language": detected_lang,
            "engine": engine_name,
            "llm_corrected": llm_used,
            "vocal_separated": use_vocal_sep and (vocals_path is not None and vocals_path != filepath),
            "lrc_file": lrc_filename,
            "json_file": json_filename,
            "lrc_preview": lrc_content,
            "total_lines": len([s for s in segments if s["text"].strip()]),
            "duration": round(segments[-1]["end"], 2) if segments else 0,
        }

    except Exception as e:
        import traceback
        traceback.print_exc()
        tasks[task_id]["status"] = "error"
        tasks[task_id]["error"] = str(e)

    finally:
        # 清理所有临时文件
        import shutil
        for tmp in [filepath]:
            try:
                if tmp and os.path.exists(tmp):
                    os.remove(tmp)
            except:
                pass
        # 清理人声分离和归一化的临时文件
        try:
            if vocals_path and vocals_path != filepath and os.path.exists(vocals_path):
                os.remove(vocals_path)
        except:
            pass
        # 清理归一化的临时文件（_norm.wav）
        try:
            stem = Path(filepath).stem
            for pattern in ["_norm.wav", "_16k.wav"]:
                norm_file = os.path.join(UPLOAD_DIR, stem + pattern)
                if os.path.exists(norm_file):
                    os.remove(norm_file)
        except:
            pass
        # 清理 demucs 临时目录
        try:
            stem = Path(filepath).stem
            demucs_dir = os.path.join(BASE_DIR, "temp_demucs", "htdemucs", stem)
            if os.path.isdir(demucs_dir):
                shutil.rmtree(demucs_dir, ignore_errors=True)
        except:
            pass


# ── API 路由 ────────────────────────────────────────

@app.route("/")
def index():
    return send_from_directory(BASE_DIR, "index.html")


@app.route("/api/upload", methods=["POST"])
def upload():
    if "file" not in request.files:
        return jsonify({"error": "没有选择文件"}), 400

    file = request.files["file"]
    if file.filename == "" or not allowed_file(file.filename):
        return jsonify({"error": f"不支持的格式。支持: {', '.join(sorted(ALLOWED_EXTENSIONS))}"}), 400

    task_id = str(uuid.uuid4())[:8]
    ext = file.filename.rsplit(".", 1)[1].lower()
    filepath = os.path.join(UPLOAD_DIR, f"{task_id}.{ext}")
    file.save(filepath)

    engine = request.form.get("engine", "funasr")
    model_name = request.form.get("model", "base")
    language = request.form.get("language", "zh")
    use_llm = request.form.get("use_llm", "true") == "true"
    use_vocal_sep = request.form.get("use_vocal_sep", "true") == "true"

    tasks[task_id] = {
        "status": "queued",
        "progress": "排队中...",
        "result": None,
        "error": None,
        "filename": file.filename,
        "created": datetime.now().isoformat(),
    }

    thread = threading.Thread(
        target=run_transcription,
        args=(task_id, filepath, engine, model_name, language, use_llm, use_vocal_sep),
        daemon=True,
    )
    thread.start()

    return jsonify({"task_id": task_id, "filename": file.filename})


@app.route("/api/status/<task_id>")
def task_status(task_id):
    if task_id not in tasks:
        return jsonify({"error": "任务不存在"}), 404
    t = tasks[task_id]
    return jsonify({
        "status": t["status"],
        "progress": t["progress"],
        "result": t["result"],
        "error": t["error"],
        "filename": t.get("filename", ""),
    })


@app.route("/api/download/<filename>")
def download(filename):
    filepath = os.path.join(OUTPUT_DIR, filename)
    if not os.path.exists(filepath):
        return jsonify({"error": "文件不存在"}), 404

    task_id = filename.split(".")[0]
    ext = filename.split(".")[-1]
    original_name = "lyrics"
    if task_id in tasks:
        original_name = Path(tasks[task_id].get("filename", "lyrics")).stem

    return send_file(filepath, as_attachment=True, download_name=f"{original_name}.{ext}")


@app.route("/api/config", methods=["GET", "POST"])
def api_config():
    """查看 / 保存配置（API Key 等）"""
    if request.method == "GET":
        cfg = load_config()
        # 隐藏 API Key 中间部分
        key = cfg.get("deepseek_api_key", "")
        if len(key) > 8:
            key = key[:4] + "****" + key[-4:]
        ds_key = cfg.get("dashscope_api_key", "")
        if len(ds_key) > 8:
            ds_key = ds_key[:4] + "****" + ds_key[-4:]
        return jsonify({
            "deepseek_api_key": key,
            "dashscope_api_key": ds_key,
            "llm_api_url": cfg.get("llm_api_url", "https://api.deepseek.com/v1/chat/completions"),
            "llm_model": cfg.get("llm_model", "deepseek-reasoner"),
            "has_key": bool(cfg.get("deepseek_api_key")),
            "has_dashscope_key": bool(cfg.get("dashscope_api_key")),
        })
    else:
        data = request.json or {}
        cfg = load_config()
        if "deepseek_api_key" in data and data["deepseek_api_key"]:
            cfg["deepseek_api_key"] = data["deepseek_api_key"]
        if "dashscope_api_key" in data and data["dashscope_api_key"]:
            cfg["dashscope_api_key"] = data["dashscope_api_key"]
        if "llm_api_url" in data and data["llm_api_url"]:
            cfg["llm_api_url"] = data["llm_api_url"]
        if "llm_model" in data and data["llm_model"]:
            cfg["llm_model"] = data["llm_model"]
        save_config(cfg)
        return jsonify({"ok": True})


# ── 歌词库管理 ─────────────────────────────────────
# 本地歌词库：LIBRARY_DIR（LyricsMaker 自己的库）
# Mac 共享目录：~/Library/Application Support/LyricsCaster/LyricsLibrary/
# 流程：识别完成 → 手动"添加到歌词库" → 在歌词库列表"同步到Mac端"

def get_mac_library_dir():
    """获取 Mac 端歌词库共享目录"""
    home = os.path.expanduser("~")
    lib_dir = os.path.join(home, "Library", "Application Support", "LyricsCaster", "LyricsLibrary")
    os.makedirs(lib_dir, exist_ok=True)
    return lib_dir


def _copy_to_dir(task_id, dest_dir):
    """将任务的歌词文件复制到目标目录，返回保存的文件名"""
    import shutil
    original_name = "lyrics"
    if task_id in tasks:
        original_name = Path(tasks[task_id].get("filename", "lyrics")).stem

    json_src = os.path.join(OUTPUT_DIR, f"{task_id}.json")
    json_dst = os.path.join(dest_dir, f"{original_name}.json")
    counter = 1
    while os.path.exists(json_dst):
        json_dst = os.path.join(dest_dir, f"{original_name}_{counter}.json")
        counter += 1
    if os.path.exists(json_src):
        shutil.copy2(json_src, json_dst)

    lrc_src = os.path.join(OUTPUT_DIR, f"{task_id}.lrc")
    lrc_dst = json_dst.replace(".json", ".lrc")
    if os.path.exists(lrc_src):
        shutil.copy2(lrc_src, lrc_dst)

    return os.path.basename(json_dst)


def _scan_library_items(lib_dir):
    """扫描指定目录下的歌词 JSON 文件"""
    items = []
    try:
        for f in sorted(os.listdir(lib_dir), reverse=True):
            if not f.endswith(".json"):
                continue
            fpath = os.path.join(lib_dir, f)
            try:
                with open(fpath, "r", encoding="utf-8") as fp:
                    data = json.load(fp)
                song = data.get("song", {})
                lyrics = data.get("lyrics", [])
                meta = data.get("meta", {})
                # 日期：优先用 meta.created，否则用文件修改时间
                created_str = meta.get("created", "")
                if not created_str:
                    try:
                        mtime = os.path.getmtime(fpath)
                        created_str = datetime.fromtimestamp(mtime).isoformat(timespec="seconds")
                    except:
                        pass
                items.append({
                    "fileName": f,
                    "title": song.get("title", Path(f).stem),
                    "artist": song.get("artist", "未知"),
                    "duration": song.get("duration", 0),
                    "lyricsCount": len(lyrics),
                    "created": created_str,
                    "generator": meta.get("generator", ""),
                    "hasLrc": os.path.exists(fpath.replace(".json", ".lrc")),
                })
            except:
                continue
    except:
        pass
    return items


@app.route("/api/library/add", methods=["POST"])
def add_to_library():
    """将识别结果添加到本地歌词库，同步到 Mac 端"""
    data = request.json or {}
    task_id = data.get("task_id", "")
    if not task_id or task_id not in tasks:
        return jsonify({"error": "任务不存在"}), 404

    try:
        # 1. 保存到本地歌词库
        saved_name = _copy_to_dir(task_id, LIBRARY_DIR)

        # 2. 同步到 Mac 共享目录
        import shutil
        mac_dir = get_mac_library_dir()
        src_json = os.path.join(LIBRARY_DIR, saved_name)
        src_lrc = src_json.replace(".json", ".lrc")
        if os.path.exists(src_json):
            shutil.copy2(src_json, os.path.join(mac_dir, saved_name))
        if os.path.exists(src_lrc):
            shutil.copy2(src_lrc, os.path.join(mac_dir, saved_name.replace(".json", ".lrc")))
        print(f"[Library] 已同步到 Mac 端: {saved_name}")

        return jsonify({"ok": True, "savedAs": saved_name})
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/library", methods=["GET"])
def list_library():
    """列出歌词库中所有歌词（合并本地库 + Mac共享库，去重）"""
    local_items = _scan_library_items(LIBRARY_DIR)
    mac_dir = get_mac_library_dir()
    mac_items = _scan_library_items(mac_dir)

    # 合并：以 fileName 去重，本地库优先
    seen = set()
    items = []
    for item in local_items:
        seen.add(item["fileName"])
        item["syncedToMac"] = item["fileName"] in {m["fileName"] for m in mac_items}
        items.append(item)
    for item in mac_items:
        if item["fileName"] not in seen:
            item["syncedToMac"] = True  # 已在 Mac 目录中
            items.append(item)

    # 应用手动排序（如果有保存的排序）
    if os.path.exists(CLOUD_ORDER_FILE):
        try:
            with open(CLOUD_ORDER_FILE, "r", encoding="utf-8") as f:
                order_data = json.load(f)
            order_list = order_data.get("order", [])
            if order_list:
                order_map = {fn: i for i, fn in enumerate(order_list)}
                items.sort(key=lambda x: order_map.get(x["fileName"], 9999))
        except Exception:
            pass

    return jsonify({"items": items, "libraryDir": LIBRARY_DIR})


@app.route("/api/library/sync-to-mac", methods=["POST"])
def sync_to_mac():
    """将歌词库中某首歌同步到 Mac 端共享目录"""
    import shutil
    data = request.json or {}
    file_name = data.get("fileName", "")
    if not file_name:
        return jsonify({"error": "缺少文件名"}), 400

    src_json = os.path.join(LIBRARY_DIR, file_name)
    if not os.path.exists(src_json):
        return jsonify({"error": "文件不存在"}), 404

    mac_dir = get_mac_library_dir()
    dst_json = os.path.join(mac_dir, file_name)

    try:
        shutil.copy2(src_json, dst_json)
        # 同步 LRC
        src_lrc = src_json.replace(".json", ".lrc")
        if os.path.exists(src_lrc):
            shutil.copy2(src_lrc, dst_json.replace(".json", ".lrc"))
        return jsonify({"ok": True, "savedAs": file_name})
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/library/upload-to-cloud", methods=["POST"])
def upload_to_cloud():
    """将本地歌词库中的歌词上传到云端服务器"""
    import urllib.request
    import urllib.error
    import ssl

    data = request.json or {}
    file_name = data.get("fileName", "")
    cloud_url = data.get("cloudUrl", "http://120.25.174.142:9090")

    if not file_name:
        return jsonify({"error": "缺少文件名"}), 400

    # 读取本地歌词 JSON
    fpath = os.path.join(LIBRARY_DIR, file_name)
    if not os.path.exists(fpath):
        fpath = os.path.join(get_mac_library_dir(), file_name)
    if not os.path.exists(fpath):
        return jsonify({"error": "文件不存在"}), 404

    try:
        with open(fpath, "r", encoding="utf-8") as f:
            content = json.load(f)

        # 读取 LRC（如果有）
        lrc_content = None
        lrc_path = fpath.replace(".json", ".lrc")
        if os.path.exists(lrc_path):
            with open(lrc_path, "r", encoding="utf-8") as f:
                lrc_content = f.read()

        # 上传到云端
        upload_data = json.dumps({
            "fileName": file_name,
            "content": content,
            "lrcContent": lrc_content,
        }).encode("utf-8")

        req = urllib.request.Request(
            f"{cloud_url}/api/library/upload",
            data=upload_data,
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=15) as resp:
            result = json.loads(resp.read().decode("utf-8"))
            return jsonify({"ok": True, "savedAs": result.get("savedAs", file_name)})

    except urllib.error.URLError as e:
        return jsonify({"error": f"无法连接云端服务器: {e}"}), 502
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/library/upload-all-to-cloud", methods=["POST"])
def upload_all_to_cloud():
    """将本地歌词库所有歌词批量上传到云端"""
    import urllib.request
    import urllib.error
    import ssl

    data = request.json or {}
    cloud_url = data.get("cloudUrl", "http://120.25.174.142:9090")

    uploaded = 0
    failed = 0
    errors = []

    for f in os.listdir(LIBRARY_DIR):
        if not f.endswith(".json"):
            continue
        fpath = os.path.join(LIBRARY_DIR, f)
        try:
            with open(fpath, "r", encoding="utf-8") as fp:
                content = json.load(fp)

            lrc_content = None
            lrc_path = fpath.replace(".json", ".lrc")
            if os.path.exists(lrc_path):
                with open(lrc_path, "r", encoding="utf-8") as fp:
                    lrc_content = fp.read()

            upload_data = json.dumps({
                "fileName": f,
                "content": content,
                "lrcContent": lrc_content,
            }).encode("utf-8")

            req = urllib.request.Request(
                f"{cloud_url}/api/library/upload",
                data=upload_data,
                headers={"Content-Type": "application/json"},
            )
            with urllib.request.urlopen(req, timeout=15) as resp:
                json.loads(resp.read().decode("utf-8"))
                uploaded += 1
        except Exception as e:
            failed += 1
            errors.append(f"{f}: {e}")

    return jsonify({
        "ok": True,
        "uploaded": uploaded,
        "failed": failed,
        "errors": errors[:5],  # 最多返回5个错误
    })


@app.route("/api/library/upload", methods=["POST"])
def receive_library_upload():
    """接收远程上传的歌词文件（供云端服务器使用）"""
    data = request.json or {}
    file_name = data.get("fileName", "")
    content = data.get("content")
    lrc_content = data.get("lrcContent")

    if not file_name or not content:
        return jsonify({"error": "缺少文件名或内容"}), 400

    # 保存 JSON
    json_path = os.path.join(LIBRARY_DIR, file_name)
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(content, f, ensure_ascii=False, indent=2)

    # 保存 LRC
    if lrc_content:
        lrc_path = json_path.replace(".json", ".lrc")
        with open(lrc_path, "w", encoding="utf-8") as f:
            f.write(lrc_content)

    print(f"[Library] 接收远程上传: {file_name}")
    return jsonify({"ok": True, "savedAs": file_name})


@app.route("/api/library/remote-delete", methods=["POST"])
def receive_remote_delete():
    """接收远程删除请求（供云端服务器使用）"""
    data = request.json or {}
    fileName = data.get("fileName", "")
    if not fileName:
        return jsonify({"error": "缺少文件名"}), 400

    json_path = os.path.join(LIBRARY_DIR, fileName)
    lrc_path = json_path.replace(".json", ".lrc")

    removed = False
    if os.path.exists(json_path):
        os.remove(json_path)
        removed = True
    if os.path.exists(lrc_path):
        os.remove(lrc_path)

    print(f"[Library] 接收远程删除: {fileName}, removed={removed}")
    return jsonify({"ok": removed})


@app.route("/api/library/delete", methods=["POST"])
def delete_from_library():
    """从本地歌词库删除指定文件（本地库 + Mac共享目录）"""
    data = request.json or {}
    fileName = data.get("fileName", "")
    if not fileName:
        return jsonify({"error": "缺少文件名"}), 400

    removed = False

    # 删除本地歌词库中的文件
    json_path = os.path.join(LIBRARY_DIR, fileName)
    lrc_path = json_path.replace(".json", ".lrc")
    if os.path.exists(json_path):
        os.remove(json_path)
        removed = True
    if os.path.exists(lrc_path):
        os.remove(lrc_path)

    # 同时删除 Mac 共享目录中的文件
    mac_dir = get_mac_library_dir()
    mac_json = os.path.join(mac_dir, fileName)
    mac_lrc = mac_json.replace(".json", ".lrc")
    if os.path.exists(mac_json):
        os.remove(mac_json)
        removed = True
    if os.path.exists(mac_lrc):
        os.remove(mac_lrc)

    return jsonify({"ok": removed})


## ── 云端歌词库管理 (代理) ──

CLOUD_SERVER = "http://120.25.174.142:9090"


CLOUD_ORDER_FILE = os.path.join(BASE_DIR, "cloud_order.json")


@app.route("/api/cloud/reorder", methods=["POST"])
def cloud_reorder():
    """保存云端歌词库的手动排序（本地+推送到云端）"""
    import urllib.request
    import urllib.error
    data = request.json or {}
    order = data.get("order", [])
    # 保存到本地
    with open(CLOUD_ORDER_FILE, "w", encoding="utf-8") as f:
        json.dump({"order": order}, f, ensure_ascii=False)
    # 同步推送到云端服务器
    try:
        req_data = json.dumps({"order": order}).encode("utf-8")
        req = urllib.request.Request(
            f"{CLOUD_SERVER}/api/cloud/reorder",
            data=req_data,
            headers={"Content-Type": "application/json"},
        )
        urllib.request.urlopen(req, timeout=5)
        print(f"[Cloud] 排序已同步到云端 ({len(order)} 首)")
    except Exception as e:
        print(f"[Cloud] 排序同步到云端失败: {e}")
    return jsonify({"ok": True})


@app.route("/api/cloud/order", methods=["GET"])
def cloud_get_order():
    """获取云端歌词库的手动排序"""
    if os.path.exists(CLOUD_ORDER_FILE):
        with open(CLOUD_ORDER_FILE, "r", encoding="utf-8") as f:
            return jsonify(json.load(f))
    return jsonify({"order": []})


@app.route("/api/cloud/library", methods=["GET"])
def cloud_list_library():
    """代理获取云端歌词库列表"""
    import urllib.request
    import urllib.error
    try:
        req = urllib.request.Request(f"{CLOUD_SERVER}/api/library", method="GET")
        with urllib.request.urlopen(req, timeout=10) as resp:
            raw = resp.read().decode("utf-8")
            content_type = resp.headers.get("Content-Type", "")
            if "json" not in content_type and raw.strip().startswith("<"):
                return jsonify({"error": "云端服务器返回了HTML而非JSON，请先部署最新代码到云端 (bash deploy.sh)"})
            data = json.loads(raw)
            return jsonify(data)
    except json.JSONDecodeError:
        return jsonify({"error": "云端返回的数据格式异常，请部署最新 app.py 到云端"})
    except urllib.error.URLError as e:
        return jsonify({"error": f"无法连接云端: {e}"})
    except Exception as e:
        return jsonify({"error": str(e)})


@app.route("/api/cloud/view/<fileName>", methods=["GET"])
def cloud_view_item(fileName):
    """代理查看云端歌词详情"""
    import urllib.request
    import urllib.error
    try:
        url = f"{CLOUD_SERVER}/api/library/view/{urllib.parse.quote(fileName)}"
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=10) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return jsonify(data)
    except urllib.error.URLError as e:
        return jsonify({"error": f"无法连接云端: {e}"}), 200
    except Exception as e:
        return jsonify({"error": str(e)}), 200


@app.route("/api/cloud/delete", methods=["POST"])
def cloud_delete_item():
    """代理删除云端歌词"""
    import urllib.request
    import urllib.error
    data = request.json or {}
    fileName = data.get("fileName", "")
    if not fileName:
        return jsonify({"error": "缺少文件名"}), 400
    try:
        req_data = json.dumps({"fileName": fileName}).encode("utf-8")
        req = urllib.request.Request(
            f"{CLOUD_SERVER}/api/library/remote-delete",
            data=req_data,
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=10) as resp:
            result = json.loads(resp.read().decode("utf-8"))
            return jsonify(result)
    except urllib.error.URLError as e:
        return jsonify({"error": f"无法连接云端: {e}"}), 502
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/cloud/download", methods=["POST"])
def cloud_download_to_local():
    """从云端下载歌词到本地歌词库"""
    import urllib.request
    import urllib.error
    data = request.json or {}
    fileName = data.get("fileName", "")
    if not fileName:
        return jsonify({"error": "缺少文件名"}), 400
    try:
        # 从云端获取歌词详情
        url = f"{CLOUD_SERVER}/api/library/view/{urllib.parse.quote(fileName)}"
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=10) as resp:
            cloud_data = json.loads(resp.read().decode("utf-8"))

        if "error" in cloud_data:
            return jsonify({"error": cloud_data["error"]}), 404

        # 保存 JSON 到本地歌词库
        json_path = os.path.join(LIBRARY_DIR, fileName)
        with open(json_path, "w", encoding="utf-8") as f:
            json.dump(cloud_data, f, ensure_ascii=False, indent=2)

        # 尝试生成 LRC
        lyrics = cloud_data.get("lyrics", [])
        if lyrics:
            song = cloud_data.get("song", {})
            lrc_lines = []
            if song.get("title"):
                lrc_lines.append(f"[ti:{song['title']}]")
            if song.get("artist"):
                lrc_lines.append(f"[ar:{song['artist']}]")
            lrc_lines.append("[re:LyricsMaker Cloud Download]")
            lrc_lines.append("")
            for seg in lyrics:
                ts = seg.get("start", seg.get("time", seg.get("ts", 0)))
                txt = seg.get("text", seg.get("w", ""))
                m, s = divmod(ts, 60)
                lrc_lines.append(f"[{int(m):02d}:{s:05.2f}]{txt}")
            lrc_path = json_path.replace(".json", ".lrc")
            with open(lrc_path, "w", encoding="utf-8") as f:
                f.write("\n".join(lrc_lines))

        # 同步到 Mac 共享目录
        try:
            import shutil
            mac_dir = get_mac_library_dir()
            if os.path.exists(json_path):
                shutil.copy2(json_path, os.path.join(mac_dir, fileName))
            lrc_p = json_path.replace(".json", ".lrc")
            if os.path.exists(lrc_p):
                shutil.copy2(lrc_p, os.path.join(mac_dir, fileName.replace(".json", ".lrc")))
        except Exception as e:
            print(f"[Cloud] Mac 同步失败: {e}")

        print(f"[Cloud] 从云端下载到本地: {fileName}")
        return jsonify({"ok": True, "savedAs": fileName})

    except urllib.error.URLError as e:
        return jsonify({"error": f"无法连接云端: {e}"}), 502
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/library/upload-local", methods=["POST"])
def upload_local_lyrics():
    """上传本地歌词文件（支持 .lrc 和 .json 格式）"""
    if "file" not in request.files:
        return jsonify({"error": "未选择文件"}), 400

    file = request.files["file"]
    if not file.filename:
        return jsonify({"error": "文件名为空"}), 400

    filename = file.filename
    ext = os.path.splitext(filename)[1].lower()

    if ext not in (".lrc", ".json"):
        return jsonify({"error": "仅支持 .lrc 和 .json 格式"}), 400

    try:
        content = file.read().decode("utf-8")

        if ext == ".json":
            # 直接保存 JSON 歌词文件
            data = json.loads(content)
            json_name = filename if filename.endswith(".json") else filename + ".json"
            json_path = os.path.join(LIBRARY_DIR, json_name)
            with open(json_path, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)

            # 如果 JSON 中包含歌词，自动生成 LRC
            lyrics = data.get("lyrics", [])
            if lyrics:
                lrc_lines = []
                for item in lyrics:
                    t = item.get("time", 0)
                    text = item.get("text", "")
                    m = int(t // 60)
                    s = t % 60
                    lrc_lines.append(f"[{m:02d}:{s:05.2f}] {text}")
                lrc_path = json_path.replace(".json", ".lrc")
                with open(lrc_path, "w", encoding="utf-8") as f:
                    f.write("\n".join(lrc_lines) + "\n")

            saved_name = json_name

        elif ext == ".lrc":
            # 解析 LRC 文件，生成标准 JSON 格式
            import re
            lines = content.strip().split("\n")
            lyrics = []
            title = os.path.splitext(filename)[0]
            artist = ""
            duration = 0

            for line in lines:
                line = line.strip()
                if not line:
                    continue
                # 解析元数据标签
                meta_match = re.match(r"\[ti:(.*?)\]", line)
                if meta_match:
                    title = meta_match.group(1).strip()
                    continue
                ar_match = re.match(r"\[ar:(.*?)\]", line)
                if ar_match:
                    artist = ar_match.group(1).strip()
                    continue
                # 跳过其他元标签
                if re.match(r"\[(al|by|offset|re|ve|id|au|la|length):.*?\]", line):
                    continue
                # 解析时间标签歌词
                time_matches = re.findall(r"\[(\d+):(\d+(?:\.\d+)?)\]", line)
                if time_matches:
                    text = re.sub(r"\[\d+:\d+(?:\.\d+)?\]\s*", "", line).strip()
                    if not text:
                        continue
                    for m_str, s_str in time_matches:
                        t = int(m_str) * 60 + float(s_str)
                        lyrics.append({"time": round(t, 2), "text": text})
                        if t > duration:
                            duration = t

            # 按时间排序
            lyrics.sort(key=lambda x: x["time"])

            # 构建标准 JSON 结构
            json_name = os.path.splitext(filename)[0] + ".json"
            json_data = {
                "song": {
                    "title": title,
                    "artist": artist or "未知",
                    "duration": round(duration, 2),
                },
                "lyrics": lyrics,
                "meta": {
                    "created": __import__("datetime").datetime.now().isoformat(timespec="seconds"),
                    "generator": "本地上传 (LRC)",
                },
            }
            json_path = os.path.join(LIBRARY_DIR, json_name)
            with open(json_path, "w", encoding="utf-8") as f:
                json.dump(json_data, f, ensure_ascii=False, indent=2)

            # 同时保存原始 LRC
            lrc_path = json_path.replace(".json", ".lrc")
            with open(lrc_path, "w", encoding="utf-8") as f:
                f.write(content)

            saved_name = json_name

        # 同步到 Mac 端
        try:
            import shutil
            mac_dir = get_mac_library_dir()
            src_json = os.path.join(LIBRARY_DIR, saved_name)
            if os.path.exists(src_json):
                shutil.copy2(src_json, os.path.join(mac_dir, saved_name))
            src_lrc = src_json.replace(".json", ".lrc")
            if os.path.exists(src_lrc):
                shutil.copy2(src_lrc, os.path.join(mac_dir, saved_name.replace(".json", ".lrc")))
            print(f"[Library] 上传歌词已同步到 Mac 端: {saved_name}")
        except Exception as e:
            print(f"[Library] Mac 同步失败: {e}")

        print(f"[Library] 本地上传成功: {saved_name}")
        return jsonify({"ok": True, "savedAs": saved_name})

    except json.JSONDecodeError:
        return jsonify({"error": "JSON 格式错误"}), 400
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/library/view/<fileName>")
def view_library_item(fileName):
    """查看歌词库中某首歌的详情（先查本地库，再查Mac共享库）"""
    fpath = os.path.join(LIBRARY_DIR, fileName)
    if not os.path.exists(fpath):
        # 回退到 Mac 共享目录
        fpath = os.path.join(get_mac_library_dir(), fileName)
    if not os.path.exists(fpath):
        return jsonify({"error": "文件不存在"}), 404

    with open(fpath, "r", encoding="utf-8") as f:
        data = json.load(f)
    return jsonify(data)


# ── 歌词搜索下载 API ──────────────────────────────

@app.route("/api/lyrics/search", methods=["POST"])
def lyrics_search():
    """搜索 QQ音乐 + 网易云 歌词"""
    import urllib.request
    import urllib.error

    data = request.json or {}
    keyword = data.get("keyword", "").strip()
    if not keyword:
        return jsonify({"error": "请输入搜索关键词"}), 400

    results = []

    # --- QQ音乐搜索 ---
    try:
        qq_body = json.dumps({
            "req_0": {
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": {"query": keyword, "page_num": 1, "num_per_page": 15, "search_type": 0}
            },
            "comm": {"ct": 6, "cv": 80600}
        }).encode()
        req = urllib.request.Request(
            "https://u.y.qq.com/cgi-bin/musicu.fcg",
            data=qq_body,
            headers={"Content-Type": "application/json", "User-Agent": "Mozilla/5.0", "Referer": "https://y.qq.com"}
        )
        with urllib.request.urlopen(req, timeout=10) as resp:
            qq_data = json.loads(resp.read().decode())
        songs = []
        req0 = qq_data.get("req_0", {}).get("data", {})
        body = req0.get("body", {}).get("song", {}).get("list", [])
        if not body:
            body = req0.get("song", {}).get("list", [])
        for s in body:
            mid = s.get("mid") or s.get("songmid", "")
            if not mid:
                continue
            name = s.get("name") or s.get("songname", "未知")
            singers = s.get("singer", [])
            artist = "/".join(si.get("name", "") for si in singers) if singers else "未知"
            album = ""
            if isinstance(s.get("album"), dict):
                album = s["album"].get("name", "")
            lang = s.get("language")
            results.append({
                "id": mid, "title": name, "artist": artist,
                "album": album, "source": "qq", "language": lang
            })
    except Exception as e:
        print(f"[LyricsSearch] QQ音乐搜索失败: {e}")

    # --- 网易云搜索 ---
    try:
        ne_url = f"https://music.163.com/api/search/get/web?csrf_token=&type=1&offset=0&total=true&limit=15&s={urllib.parse.quote(keyword)}"
        req = urllib.request.Request(ne_url, headers={
            "User-Agent": "Mozilla/5.0",
            "Referer": "https://music.163.com",
        })
        with urllib.request.urlopen(req, timeout=10) as resp:
            ne_data = json.loads(resp.read().decode())
        songs = ne_data.get("result", {}).get("songs", [])
        for s in songs:
            sid = str(s.get("id", ""))
            name = s.get("name", "未知")
            artists = s.get("artists", [])
            artist = "/".join(a.get("name", "") for a in artists)
            album = s.get("album", {}).get("name", "") if isinstance(s.get("album"), dict) else ""
            results.append({
                "id": sid, "title": name, "artist": artist,
                "album": album, "source": "netease", "language": None
            })
    except Exception as e:
        print(f"[LyricsSearch] 网易云搜索失败: {e}")

    return jsonify({"results": results})


@app.route("/api/lyrics/fetch", methods=["POST"])
def lyrics_fetch():
    """获取指定歌曲的歌词"""
    import urllib.request
    import urllib.error
    import base64

    data = request.json or {}
    song_id = data.get("id", "")
    source = data.get("source", "")
    title = data.get("title", "未知")
    artist = data.get("artist", "未知")

    if not song_id or not source:
        return jsonify({"error": "缺少参数"}), 400

    lyrics_lines = []
    trans_lines = []

    if source == "qq":
        # QQ音乐歌词
        try:
            body = json.dumps({
                "req_0": {
                    "module": "music.musichallSong.PlayLyricInfo",
                    "method": "GetPlayLyricInfo",
                    "param": {"songMID": song_id, "songID": 0}
                },
                "comm": {"ct": 6, "cv": 80600}
            }).encode()
            req = urllib.request.Request(
                "https://u.y.qq.com/cgi-bin/musicu.fcg",
                data=body,
                headers={"Content-Type": "application/json", "User-Agent": "Mozilla/5.0", "Referer": "https://y.qq.com"}
            )
            with urllib.request.urlopen(req, timeout=10) as resp:
                qq_data = json.loads(resp.read().decode())
            data_obj = qq_data.get("req_0", {}).get("data", {})

            # 解析歌词
            lyric_raw = data_obj.get("lyric", "")
            if lyric_raw:
                if "[" in lyric_raw:
                    lyric_text = lyric_raw
                else:
                    try:
                        lyric_text = base64.b64decode(lyric_raw).decode("utf-8")
                    except:
                        lyric_text = lyric_raw
                lyrics_lines = _parse_lrc(lyric_text)

            # 解析翻译
            trans_raw = data_obj.get("trans", "")
            if trans_raw:
                if "[" in trans_raw:
                    trans_text = trans_raw
                else:
                    try:
                        trans_text = base64.b64decode(trans_raw).decode("utf-8")
                    except:
                        trans_text = trans_raw
                trans_lines = _parse_lrc(trans_text)

        except Exception as e:
            return jsonify({"error": f"QQ音乐歌词获取失败: {e}"}), 500

    elif source == "netease":
        # 网易云歌词
        try:
            ne_url = f"https://music.163.com/api/song/lyric?id={song_id}&lv=1&tv=1&rv=1"
            req = urllib.request.Request(ne_url, headers={
                "User-Agent": "Mozilla/5.0", "Referer": "https://music.163.com",
            })
            with urllib.request.urlopen(req, timeout=10) as resp:
                ne_data = json.loads(resp.read().decode())
            lrc_text = ne_data.get("lrc", {}).get("lyric", "")
            if lrc_text:
                lyrics_lines = _parse_lrc(lrc_text)
            tlrc_text = ne_data.get("tlyric", {}).get("lyric", "")
            if tlrc_text:
                trans_lines = _parse_lrc(tlrc_text)
        except Exception as e:
            return jsonify({"error": f"网易云歌词获取失败: {e}"}), 500
    else:
        return jsonify({"error": "不支持的来源"}), 400

    # 合并翻译
    if trans_lines:
        trans_map = {round(t["time"], 1): t["text"] for t in trans_lines}
        for l in lyrics_lines:
            key = round(l["time"], 1)
            if key in trans_map:
                l["translation"] = trans_map[key]

    return jsonify({
        "title": title, "artist": artist,
        "lyrics": lyrics_lines,
        "source": source,
    })


@app.route("/api/lyrics/save", methods=["POST"])
def lyrics_save():
    """保存编辑后的歌词到歌词库"""
    import shutil

    data = request.json or {}
    title = data.get("title", "未知")
    artist = data.get("artist", "未知")
    lyrics = data.get("lyrics", [])

    if not lyrics:
        return jsonify({"error": "歌词为空"}), 400

    # 生成文件名
    safe_title = re.sub(r'[\\/:*?"<>|]', '', title)
    safe_artist = re.sub(r'[\\/:*?"<>|]', '', artist)
    file_name = f"{safe_artist}-{safe_title}.json"

    # 构建 JSON 内容（兼容 iOS 端格式）
    lyric_items = []
    for l in lyrics:
        item = {"time": l.get("time", 0), "text": l.get("text", "")}
        if l.get("translation"):
            item["translation"] = l["translation"]
        lyric_items.append(item)

    content = {
        "song": {"title": title, "artist": artist, "album": "", "duration": lyric_items[-1]["time"] if lyric_items else 0},
        "lyrics": lyric_items,
        "generator": "歌词下载",
        "created": datetime.now().strftime("%Y-%m-%d %H:%M"),
    }

    # 保存到本地歌词库
    fpath = os.path.join(LIBRARY_DIR, file_name)
    with open(fpath, "w", encoding="utf-8") as f:
        json.dump(content, f, ensure_ascii=False, indent=2)

    # 生成 LRC 文件
    lrc_path = fpath.replace(".json", ".lrc")
    with open(lrc_path, "w", encoding="utf-8") as f:
        f.write(f"[ti:{title}]\n[ar:{artist}]\n")
        for l in lyric_items:
            mins = int(l["time"]) // 60
            secs = l["time"] % 60
            f.write(f"[{mins:02d}:{secs:05.2f}]{l['text']}\n")

    # 同步到 Mac 共享目录
    mac_dir = get_mac_library_dir()
    try:
        shutil.copy2(fpath, os.path.join(mac_dir, file_name))
        if os.path.exists(lrc_path):
            shutil.copy2(lrc_path, os.path.join(mac_dir, file_name.replace(".json", ".lrc")))
    except Exception as e:
        print(f"[LyricsSave] Mac同步失败: {e}")

    return jsonify({"ok": True, "fileName": file_name})


def _parse_lrc(lrc_text):
    """解析 LRC 格式歌词"""
    import re
    lines = []
    time_pattern = re.compile(r'\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]')
    tag_pattern = re.compile(r'\[[^\]]*\]')

    for raw_line in lrc_text.split("\n"):
        raw_line = raw_line.strip()
        if not raw_line:
            continue
        matches = list(time_pattern.finditer(raw_line))
        if not matches:
            continue
        text = tag_pattern.sub("", raw_line).strip()
        if not text:
            continue
        for m in matches:
            mins = int(m.group(1))
            secs = float(m.group(2))
            ms = 0
            if m.group(3):
                ms_str = m.group(3)
                ms_val = float(ms_str)
                ms = ms_val / (100 if len(ms_str) <= 2 else 1000)
            t = round(mins * 60 + secs + ms, 2)
            lines.append({"time": t, "text": text})

    lines.sort(key=lambda x: x["time"])
    return lines


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 9090
    print(f"""
╔══════════════════════════════════════════════════╗
║          歌词制作器 - LyricsMaker v3             ║
║  阿里云百炼(歌唱识别) + DeepSeek Reasoner 校正   ║
╠══════════════════════════════════════════════════╣
║  打开浏览器访问: http://localhost:{port}            ║
╚══════════════════════════════════════════════════╝
    """)
    app.run(host="0.0.0.0", port=port, debug=False)
