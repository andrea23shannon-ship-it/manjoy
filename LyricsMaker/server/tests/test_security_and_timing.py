import importlib.util
import io
import json
import threading
from pathlib import Path

import pytest


SERVER_DIR = Path(__file__).resolve().parents[1]


@pytest.fixture(scope="module")
def app_module():
    spec = importlib.util.spec_from_file_location("lyricmaker_test_app", SERVER_DIR / "app.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture()
def isolated_app(app_module, monkeypatch, tmp_path):
    library_dir = tmp_path / "library"
    upload_dir = tmp_path / "uploads"
    output_dir = tmp_path / "output"
    for directory in (library_dir, upload_dir, output_dir):
        directory.mkdir()

    token_file = tmp_path / ".library_token"
    token_file.write_text("test-token", encoding="utf-8")
    (tmp_path / "editor_timing.js").write_bytes((SERVER_DIR / "editor_timing.js").read_bytes())

    monkeypatch.setattr(app_module, "BASE_DIR", str(tmp_path))
    monkeypatch.setattr(app_module, "LIBRARY_DIR", str(library_dir))
    monkeypatch.setattr(app_module, "UPLOAD_DIR", str(upload_dir))
    monkeypatch.setattr(app_module, "OUTPUT_DIR", str(output_dir))
    monkeypatch.setattr(app_module, "CONFIG_FILE", str(tmp_path / "config.json"))
    monkeypatch.setattr(app_module, "LIBRARY_TOKEN_FILE", str(token_file))
    monkeypatch.setattr(app_module, "ALLOW_LEGACY_PUBLIC_LIBRARY_READS", False)
    monkeypatch.setattr(app_module, "_QQ_CACHE_FILE", str(tmp_path / "qq_search_cache.json"))
    monkeypatch.setattr(app_module, "_LYRIC_CACHE_FILE", str(tmp_path / "qq_lyric_cache.json"))
    monkeypatch.setattr(app_module, "_CONFIRMED_FILE", str(tmp_path / "qq_confirmed_songs.json"))

    app_module.tasks.clear()
    app_module._QQ_CACHE.clear()
    app_module._LYRIC_CACHE.clear()
    app_module._CONFIRMED.clear()
    app_module._rate_limit_buckets.clear()
    app_module.app.config.update(TESTING=True, MAX_CONTENT_LENGTH=1024 * 1024)

    return app_module, app_module.app.test_client(), tmp_path


def auth_headers():
    return {"X-Library-Token": "test-token"}


def test_library_write_requires_token(isolated_app):
    _, client, _ = isolated_app
    response = client.post(
        "/api/library/upload",
        json={"fileName": "song.json", "content": {"song": {"title": "Song"}}},
    )
    assert response.status_code == 401


def test_library_paths_cannot_escape_instance(isolated_app):
    _, client, tmp_path = isolated_app
    payload = {
        "fileName": "../outside.json",
        "content": {"song": {"title": "Song"}},
        "lrcContent": "attacker-controlled",
    }
    response = client.post("/api/library/upload", json=payload, headers=auth_headers())
    assert response.status_code == 400
    assert not (tmp_path / "outside.json").exists()

    response = client.post(
        "/api/library/delete",
        json={"fileName": "../outside.json"},
        headers=auth_headers(),
    )
    assert response.status_code == 400


def test_valid_library_upload_is_atomic_and_local(isolated_app):
    _, client, tmp_path = isolated_app
    response = client.post(
        "/api/library/upload",
        json={
            "fileName": "安全歌曲.json",
            "content": {"song": {"title": "安全歌曲"}, "lyrics": []},
            "lrcContent": "[00:01.00]歌词",
        },
        headers=auth_headers(),
    )
    assert response.status_code == 200
    assert json.loads((tmp_path / "library" / "安全歌曲.json").read_text(encoding="utf-8"))["song"]["title"] == "安全歌曲"
    assert (tmp_path / "library" / "安全歌曲.lrc").read_text(encoding="utf-8") == "[00:01.00]歌词"


def test_legacy_read_compatibility_is_explicit_and_read_only(isolated_app, monkeypatch):
    app_module, client, tmp_path = isolated_app
    song = {"song": {"title": "Legacy"}, "lyrics": [{"time": 1.0, "text": "line"}]}
    (tmp_path / "library" / "legacy.json").write_text(json.dumps(song), encoding="utf-8")

    assert client.get("/api/library?strict_auth=1").status_code == 401
    assert client.get("/api/library/view/legacy.json").status_code == 403

    monkeypatch.setattr(app_module, "ALLOW_LEGACY_PUBLIC_LIBRARY_READS", True)
    listing = client.get("/api/library")
    assert listing.status_code == 200
    assert listing.get_json()["items"][0]["fileName"] == "legacy.json"
    assert client.get("/api/library/view/legacy.json").get_json()["song"]["title"] == "Legacy"
    assert client.post("/api/library/update", json={"fileName": "legacy.json"}).status_code == 403


def test_config_is_private_and_rejects_untrusted_endpoint(isolated_app):
    _, client, _ = isolated_app
    assert client.get("/api/config").status_code == 401

    response = client.post(
        "/api/config",
        json={"deepseek_api_key": "secret", "llm_api_url": "http://attacker.invalid/v1"},
        headers=auth_headers(),
    )
    assert response.status_code == 400


def test_cloud_sync_does_not_accept_request_supplied_host(isolated_app, monkeypatch):
    app_module, client, tmp_path = isolated_app
    (tmp_path / "library" / "song.json").write_text('{"song":{"title":"Song"}}', encoding="utf-8")
    called = False

    def fail_if_called(*args, **kwargs):
        nonlocal called
        called = True
        raise AssertionError("network should not be called")

    import urllib.request

    monkeypatch.setattr(urllib.request, "urlopen", fail_if_called)
    response = client.post(
        "/api/library/upload-to-cloud",
        json={"fileName": "song.json", "cloudUrl": "http://attacker.invalid"},
        headers=auth_headers(),
    )
    assert response.status_code == 400
    assert called is False


def test_cache_contribution_is_bounded(isolated_app):
    _, client, _ = isolated_app
    response = client.post(
        "/api/cache/contribute",
        json={
            "id": "song-id",
            "source": "qq",
            "title": "Song",
            "artist": "Artist",
            "lyrics": [{"time": index, "text": "line"} for index in range(1001)],
        },
    )
    assert response.status_code == 400


def test_cache_persistence_remains_valid_during_concurrent_contributions(isolated_app):
    app_module, _, tmp_path = isolated_app
    statuses = []

    def contribute(index):
        with app_module.app.test_client() as client:
            response = client.post(
                "/api/cache/contribute",
                json={
                    "id": f"song-{index}",
                    "source": "qq",
                    "title": f"<img src=x onerror=alert({index})>",
                    "artist": "Artist",
                    "keyword": f"keyword-{index}",
                    "lyrics": [{"time": 1.0, "text": "line"}],
                },
            )
            statuses.append(response.status_code)

    threads = [threading.Thread(target=contribute, args=(index,)) for index in range(20)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()

    assert statuses == [200] * 20
    for name in ("qq_search_cache.json", "qq_lyric_cache.json", "qq_confirmed_songs.json"):
        assert isinstance(json.loads((tmp_path / name).read_text(encoding="utf-8")), dict)
    assert len(json.loads((tmp_path / "qq_confirmed_songs.json").read_text(encoding="utf-8"))) == 20


def test_cache_pages_escape_untrusted_song_metadata(app_module):
    assert "escapeHtml(x.title)" in app_module.CACHE_PAGE_HTML
    assert "escapeHtml(x.artist)" in app_module.CACHE_PAGE_HTML
    index_html = (SERVER_DIR / "index.html").read_text(encoding="utf-8")
    assert "${esc(x.title)}" in index_html
    assert "${esc(x.artist)}" in index_html
    assert "delQQCache('${x.id}')" not in index_html


def test_upload_size_limit_returns_413(isolated_app):
    app_module, client, _ = isolated_app
    app_module.app.config["MAX_CONTENT_LENGTH"] = 128
    response = client.post(
        "/api/upload",
        data={"file": (io.BytesIO(b"x" * 1024), "song.mp3")},
        headers=auth_headers(),
        content_type="multipart/form-data",
    )
    assert response.status_code == 413


def test_non_audio_api_body_limit_is_enforced_before_json_parsing(isolated_app, monkeypatch):
    app_module, client, _ = isolated_app
    monkeypatch.setattr(app_module, "MAX_JSON_BYTES", 128)
    response = client.post(
        "/api/library/upload",
        json={"fileName": "song.json", "content": {"lyrics": "x" * 512}},
        headers=auth_headers(),
    )
    assert response.status_code == 413


def test_direct_clients_cannot_spoof_rate_limit_identity(isolated_app):
    app_module, _, _ = isolated_app
    with app_module.app.test_request_context(
        "/", headers={"X-Real-IP": "8.8.8.8"}, environ_base={"REMOTE_ADDR": "203.0.113.9"}
    ):
        assert app_module.allow_rate_limited_request("spoof-test", 1)
    with app_module.app.test_request_context(
        "/", headers={"X-Real-IP": "1.1.1.1"}, environ_base={"REMOTE_ADDR": "203.0.113.9"}
    ):
        assert not app_module.allow_rate_limited_request("spoof-test", 1)


def test_editor_timing_script_is_served(isolated_app):
    _, client, _ = isolated_app
    response = client.get("/editor_timing.js")
    assert response.status_code == 200
    assert b"planMashupInsert" in response.data


@pytest.mark.parametrize(
    ("tag", "expected"),
    [("[00:01.5]line", 1.5), ("[00:01.05]line", 1.05), ("[00:01.500]line", 1.5)],
)
def test_lrc_fraction_precision(app_module, tag, expected):
    assert app_module._parse_lrc(tag)[0]["time"] == expected


def test_corrected_lines_keep_full_timeline(app_module):
    original = [
        {"start": 0.0, "end": 8.0, "text": "a"},
        {"start": 10.0, "end": 18.0, "text": "b"},
        {"start": 20.0, "end": 30.0, "text": "c"},
    ]
    corrected = app_module.redistribute_corrected_lines(original, ["第一句", "第二句"])
    assert corrected == [
        {"start": 0.0, "end": 15.0, "text": "第一句"},
        {"start": 15.0, "end": 30.0, "text": "第二句"},
    ]


def test_corrected_lines_preserve_original_timing_when_line_count_matches(app_module):
    original = [
        {"start": 1.25, "end": 3.75, "text": "a"},
        {"start": 8.5, "end": 12.0, "text": "b"},
    ]
    assert app_module.redistribute_corrected_lines(original, ["甲", "乙"]) == [
        {"start": 1.25, "end": 3.75, "text": "甲"},
        {"start": 8.5, "end": 12.0, "text": "乙"},
    ]
