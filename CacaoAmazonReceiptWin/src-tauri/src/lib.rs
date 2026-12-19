// CacaoAmazonReceipt Windows 版の Rust 側。zip の中身を読む・取り込んだ PDF を置く・ファイルを書き出す、を受け持つ。
// PDF の文字の読み取り・項目の読み取り・PDF の結合と画面は src/（TypeScript。pdf.js と pdf-lib）。
//
// 置き場所: %APPDATA%\com.ictcacao.cacaoamazonreceiptwin\
//   pdf\<SHA-256>.pdf … 取り込んだ請求書 PDF（元の zip を消しても残る）
//   catalog.json      … 読み取った項目とチェックの状態
use serde::Serialize;
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use std::fs;
use std::io::{Cursor, Read, Seek};
use std::path::{Path, PathBuf};
use tauri::{AppHandle, Emitter, Manager};
use tauri_plugin_opener::OpenerExt;

fn base_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let d = app.path().app_data_dir().map_err(|e| e.to_string())?;
    fs::create_dir_all(d.join("pdf")).map_err(|e| e.to_string())?;
    Ok(d)
}

fn pdf_path(app: &AppHandle, id: &str) -> Result<PathBuf, String> {
    // id は SHA-256 の 16 進（64 文字）だけを受け付ける（ほかの場所を読ませない）
    if id.len() != 64 || !id.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err("PDF の id が正しくありません".into());
    }
    Ok(base_dir(app)?.join("pdf").join(format!("{id}.pdf")))
}

#[derive(Serialize)]
struct CsvFile {
    name: String,
    text: String,
}

#[derive(Serialize)]
struct ScanResult {
    /// 見つけた請求書 PDF の数（すでにあるものも含む）
    found: usize,
    /// 新しく置いた PDF の id
    new_ids: Vec<String>,
    csvs: Vec<CsvFile>,
}

struct Scan<'a> {
    app: &'a AppHandle,
    pdf_dir: PathBuf,
    known: HashSet<String>,
    found: usize,
    new_ids: Vec<String>,
    csvs: Vec<CsvFile>,
}

impl Scan<'_> {
    fn progress(&self) {
        if self.found % 25 == 0 {
            let _ = self.app.emit("scan-progress", self.found);
        }
    }

    fn take_pdf(&mut self, data: &[u8]) -> Result<(), String> {
        self.found += 1;
        self.progress();
        let id = hex(&Sha256::digest(data));
        if self.known.contains(&id) {
            return Ok(());
        }
        let dest = self.pdf_dir.join(format!("{id}.pdf"));
        if !dest.exists() {
            let tmp = dest.with_extension("tmp");
            fs::write(&tmp, data).map_err(|e| e.to_string())?;
            fs::rename(&tmp, &dest).map_err(|e| e.to_string())?;
        }
        self.known.insert(id.clone());
        self.new_ids.push(id);
        Ok(())
    }

    fn take_entry(&mut self, name: &str, data: Vec<u8>) -> Result<(), String> {
        let lower = name.to_lowercase();
        let file = name.rsplit(['/', '\\']).next().unwrap_or(name);
        if lower.ends_with(".pdf") && name.contains("TransactionalInvoicing") {
            self.take_pdf(&data)?;
        } else if file == "Order History.csv" || file == "Digital Content Orders.csv" {
            self.csvs.push(CsvFile { name: file.to_string(), text: String::from_utf8_lossy(&data).into_owned() });
        } else if lower.ends_with(".zip") {
            // zip の中の zip（1 段まで想定。深くても読む）
            self.zip(Cursor::new(data))?;
        }
        Ok(())
    }

    fn zip<R: Read + Seek>(&mut self, r: R) -> Result<(), String> {
        let mut z = zip::ZipArchive::new(r).map_err(|e| format!("zip を開けませんでした: {e}"))?;
        for i in 0..z.len() {
            let mut f = z.by_index(i).map_err(|e| e.to_string())?;
            if f.is_dir() {
                continue;
            }
            let name = f.name().to_string();
            let lower = name.to_lowercase();
            let file = name.rsplit('/').next().unwrap_or(&name).to_string();
            let wanted = (lower.ends_with(".pdf") && name.contains("TransactionalInvoicing"))
                || file == "Order History.csv"
                || file == "Digital Content Orders.csv"
                || lower.ends_with(".zip");
            if !wanted {
                continue;
            }
            let mut data = Vec::with_capacity(f.size() as usize);
            f.read_to_end(&mut data).map_err(|e| format!("{name}: {e}"))?;
            drop(f);
            self.take_entry(&name, data)?;
        }
        Ok(())
    }

    fn dir(&mut self, dir: &Path) -> Result<(), String> {
        let mut entries: Vec<PathBuf> = fs::read_dir(dir).map_err(|e| e.to_string())?.flatten().map(|e| e.path()).collect();
        entries.sort();
        for p in entries {
            let name = p.file_name().and_then(|s| s.to_str()).unwrap_or("");
            if name.starts_with('.') {
                continue;
            }
            if p.is_dir() {
                self.dir(&p)?;
            } else {
                let full = p.to_string_lossy().replace('\\', "/");
                let lower = full.to_lowercase();
                let wanted = (lower.ends_with(".pdf") && full.contains("TransactionalInvoicing"))
                    || name == "Order History.csv"
                    || name == "Digital Content Orders.csv"
                    || lower.ends_with(".zip");
                if wanted {
                    let data = fs::read(&p).map_err(|e| format!("{}: {e}", p.display()))?;
                    self.take_entry(&full, data)?;
                }
            }
        }
        Ok(())
    }
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// zip（いくつでも）・展開したフォルダから、請求書 PDF を取り込み、注文の CSV を返す
#[tauri::command]
async fn scan_sources(app: AppHandle, paths: Vec<String>, known: Vec<String>) -> Result<ScanResult, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let pdf_dir = base_dir(&app)?.join("pdf");
        let mut s = Scan { app: &app, pdf_dir, known: known.into_iter().collect(), found: 0, new_ids: vec![], csvs: vec![] };
        for p in &paths {
            let path = PathBuf::from(p);
            if path.is_dir() {
                s.dir(&path)?;
            } else if p.to_lowercase().ends_with(".zip") {
                let f = fs::File::open(&path).map_err(|e| format!("{p}: {e}"))?;
                s.zip(std::io::BufReader::new(f)).map_err(|e| format!("{}: {e}", path.file_name().and_then(|n| n.to_str()).unwrap_or(p)))?;
            }
        }
        let _ = app.emit("scan-progress", s.found);
        Ok(ScanResult { found: s.found, new_ids: s.new_ids, csvs: s.csvs })
    })
    .await
    .map_err(|e| e.to_string())?
}

/// 取り込んだ PDF の中身（画面側の pdf.js・pdf-lib で読む）
#[tauri::command]
fn read_pdf(app: AppHandle, id: String) -> Result<tauri::ipc::Response, String> {
    let data = fs::read(pdf_path(&app, &id)?).map_err(|e| e.to_string())?;
    Ok(tauri::ipc::Response::new(data))
}

#[tauri::command]
fn load_catalog(app: AppHandle) -> Result<Option<String>, String> {
    let p = base_dir(&app)?.join("catalog.json");
    match fs::read_to_string(&p) {
        Ok(s) => Ok(Some(s)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}

#[tauri::command]
fn save_catalog(app: AppHandle, json: String) -> Result<(), String> {
    let p = base_dir(&app)?.join("catalog.json");
    let tmp = p.with_extension("json.tmp");
    fs::write(&tmp, json).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &p).map_err(|e| e.to_string())
}

/// 作った PDF を書き出す。本体はそのままのバイト列で受け、保存先は path ヘッダ（URL エンコード）で受ける
#[tauri::command]
fn write_file(request: tauri::ipc::Request) -> Result<(), String> {
    let tauri::ipc::InvokeBody::Raw(data) = request.body() else {
        return Err("書き出す中身がありません".into());
    };
    let path = request
        .headers()
        .get("path")
        .and_then(|v| v.to_str().ok())
        .map(|s| percent_decode(s))
        .ok_or("保存先がありません")?;
    let p = PathBuf::from(path);
    let tmp = p.with_extension("tmp-cacao");
    fs::write(&tmp, data).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &p).map_err(|e| e.to_string())
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[tauri::command]
fn write_text(path: String, text: String) -> Result<(), String> {
    fs::write(&path, text).map_err(|e| e.to_string())
}

#[tauri::command]
fn open_pdf(app: AppHandle, id: String) -> Result<(), String> {
    let p = pdf_path(&app, &id)?;
    app.opener().open_path(p.to_string_lossy(), None::<&str>).map_err(|e| e.to_string())
}

#[tauri::command]
fn open_url(app: AppHandle, url: String) -> Result<(), String> {
    if !url.starts_with("https://www.amazon.co.jp/") {
        return Err("Amazon.co.jp 以外は開きません".into());
    }
    app.opener().open_url(url, None::<&str>).map_err(|e| e.to_string())
}

#[tauri::command]
fn reveal(app: AppHandle, path: String) -> Result<(), String> {
    app.opener().reveal_item_in_dir(path).map_err(|e| e.to_string())
}

/// 起動のときに渡されたファイル（exe のアイコンに zip を落とした・「プログラムから開く」）
#[tauri::command]
fn startup_paths() -> Vec<String> {
    std::env::args()
        .skip(1)
        .filter(|a| !a.starts_with('-') && Path::new(a).exists())
        .collect()
}

#[tauri::command]
fn data_dir(app: AppHandle) -> Result<String, String> {
    Ok(base_dir(&app)?.to_string_lossy().into_owned())
}

/// 取り込んだ PDF と catalog.json を消す
#[tauri::command]
fn erase_all(app: AppHandle) -> Result<(), String> {
    let d = base_dir(&app)?;
    let _ = fs::remove_dir_all(d.join("pdf"));
    let _ = fs::remove_file(d.join("catalog.json"));
    fs::create_dir_all(d.join("pdf")).map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            scan_sources,
            read_pdf,
            load_catalog,
            save_catalog,
            write_file,
            write_text,
            open_pdf,
            open_url,
            reveal,
            data_dir,
            startup_paths,
            erase_all
        ])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
