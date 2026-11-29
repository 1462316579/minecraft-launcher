//! 版本管理：解析 Minecraft 版本 JSON、获取版本列表

use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// Minecraft 版本清单条目
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct VersionManifest {
    pub latest: VersionLatest,
    pub versions: Vec<VersionEntry>,
}

/// 最新版本引用
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct VersionLatest {
    pub release: String,
    pub snapshot: String,
}

/// 单个版本条目
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct VersionEntry {
    pub id: String,
    #[serde(default)]
    pub r#type: String,
    pub url: String,
    pub time: String,
    // Mojang 版本清单使用 camelCase，必须显式重命名，否则反序列化会失败
    #[serde(rename = "releaseTime")]
    pub release_time: String,
}

/// 完整版本 JSON（版本元数据）
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct VersionJson {
    pub id: String,
    #[serde(rename = "inheritsFrom")]
    pub inherits_from: Option<String>,
    pub arguments: Option<serde_json::Value>,
    pub downloads: VersionDownloads,
    pub libraries: Vec<Library>,
    #[serde(rename = "assetIndex")]
    pub asset_index: AssetIndex,
    #[serde(rename = "mainClass")]
    pub main_class: String,
    #[serde(rename = "minecraftArguments")]
    pub minecraft_arguments: Option<String>,
}

/// 下载资源
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct VersionDownloads {
    pub client: DownloadInfo,
    pub server: Option<DownloadInfo>,
}

/// 下载文件信息
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct DownloadInfo {
    pub sha1: String,
    pub size: i64,
    pub url: String,
}

/// 库文件
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Library {
    pub name: String,
    pub downloads: Option<LibraryDownloads>,
    #[serde(default)]
    pub rules: Vec<LibraryRule>,
    #[serde(default)]
    pub natives: HashMap<String, String>,
}

/// 库下载信息
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct LibraryDownloads {
    pub artifact: Option<DownloadInfo>,
    #[serde(default)]
    pub classifiers: HashMap<String, DownloadInfo>,
}

/// 库规则
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct LibraryRule {
    pub action: String,
    #[serde(default)]
    pub os: Option<LibraryOs>,
}

/// 操作系统规则
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct LibraryOs {
    pub name: String,
}

/// 资源索引
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct AssetIndex {
    pub id: String,
    pub sha1: String,
    pub size: i64,
    #[serde(rename = "totalSize")]
    pub total_size: i64,
    pub url: String,
}

/// 公告中的单语言文本（对应 FCL Announcement.Content）
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct AnnouncementContent {
    pub lang: String,
    pub text: String,
}

/// 公告数据模型（对应 FCL Announcement.java / announcement_v2.txt）
#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Announcement {
    pub id: i32,
    pub significant: bool,
    #[serde(default)]
    pub outdated: bool,
    #[serde(default = "default_version_bound")]
    pub min_version: i32,
    #[serde(default = "default_version_bound")]
    pub max_version: i32,
    #[serde(default)]
    pub specific_lang: Vec<String>,
    pub title: Vec<AnnouncementContent>,
    pub date: String,
    pub content: Vec<AnnouncementContent>,
}

fn default_version_bound() -> i32 {
    -1
}

impl Announcement {
    /// 按语言标签挑选文本，未匹配时回退到第一种语言
    fn localized_text(entries: &[AnnouncementContent], lang: &str) -> String {
        entries
            .iter()
            .find(|entry| lang.contains(&entry.lang))
            .or_else(|| entries.first())
            .map(|entry| entry.text.clone())
            .unwrap_or_default()
    }

    pub fn display_title(&self, lang: &str) -> String {
        Self::localized_text(&self.title, lang)
    }

    pub fn display_content(&self, lang: &str) -> String {
        Self::localized_text(&self.content, lang)
    }

    /// 是否适合展示给当前版本/语言的启动器
    pub fn should_display(&self, launcher_version: i32, lang: &str) -> bool {
        if self.outdated {
            return false;
        }
        if self.min_version != -1 && self.min_version > launcher_version {
            return false;
        }
        if self.max_version != -1 && self.max_version < launcher_version {
            return false;
        }
        if !self.specific_lang.is_empty()
            && !self
                .specific_lang
                .iter()
                .any(|allowed| lang.contains(allowed))
        {
            return false;
        }
        !self.title.is_empty() && !self.content.is_empty()
    }
}

/// 公告下载源（双语分流，对应 FCL ANNOUNCEMENT_URL / ANNOUNCEMENT_URL_CN）
pub const ANNOUNCEMENT_URL: &str =
    "https://raw.githubusercontent.com/FCL-Team/FCL-Repo/refs/heads/main/res/announcement_v2.txt";
pub const ANNOUNCEMENT_URL_CN: &str =
    "https://gitee.com/fcl-team/FCL-Repo/raw/main/res/announcement_v2.txt";

/// 拉取公告 JSON
pub async fn fetch_announcement(cn: bool) -> Result<Announcement, String> {
    let url = if cn {
        ANNOUNCEMENT_URL_CN
    } else {
        ANNOUNCEMENT_URL
    };
    let client = reqwest::Client::new();
    let resp = client
        .get(url)
        .send()
        .await
        .map_err(|e| format!("获取公告失败: {}", e))?
        .error_for_status()
        .map_err(|e| format!("公告服务返回错误: {}", e))?;
    let announcement: Announcement = resp
        .json()
        .await
        .map_err(|e| format!("解析公告失败: {}", e))?;
    Ok(announcement)
}

/// 版本清单下载地址（官方）
pub const VERSION_MANIFEST_URL: &str = "https://launchermeta.mojang.com/mc/game/version_manifest.json";

/// 拉取版本清单
pub async fn fetch_version_manifest() -> Result<VersionManifest, String> {
    let client = reqwest::Client::new();
    let resp = client
        .get(VERSION_MANIFEST_URL)
        .send()
        .await
        .map_err(|e| format!("获取版本清单失败: {}", e))?;
    let manifest: VersionManifest = resp
        .json()
        .await
        .map_err(|e| format!("解析版本清单失败: {}", e))?;
    Ok(manifest)
}

/// 获取指定版本的详细 JSON
pub async fn fetch_version_json(url: &str) -> Result<VersionJson, String> {
    let client = reqwest::Client::new();
    let resp = client
        .get(url)
        .send()
        .await
        .map_err(|e| format!("获取版本 JSON 失败: {}", e))?;
    let version: VersionJson = resp
        .json()
        .await
        .map_err(|e| format!("解析版本 JSON 失败: {}", e))?;
    Ok(version)
}

/// 按 Mojang rules 判断库是否适用于指定系统
pub fn library_allowed(lib: &Library, os_name: &str) -> bool {
    if lib.rules.is_empty() {
        return true;
    }
    // 只有 allow 规则时默认拒绝；只有 disallow 规则时默认允许
    let mut allowed = !lib.rules.iter().any(|r| r.action == "allow");
    for rule in &lib.rules {
        let applies = rule.os.as_ref().map_or(true, |o| o.name == os_name);
        if applies {
            allowed = rule.action == "allow";
        }
    }
    allowed
}

/// 过滤出适用于当前平台的库文件
pub fn filter_applicable_libraries(libs: &[Library]) -> Vec<&Library> {
    libs.iter().filter(|lib| library_allowed(lib, "linux")).collect()
}

/// 获取库文件下载 URL（Maven 路径）
pub fn library_download_url(lib: &Library) -> Option<String> {
    let parts: Vec<&str> = lib.name.split(':').collect();
    if parts.len() != 3 {
        return None;
    }
    let group = parts[0].replace('.', "/");
    let artifact = parts[1];
    let version = parts[2];
    let base = "https://libraries.minecraft.net/";
    // Maven 路径：group/artifact/version/artifact-version.jar
    Some(format!(
        "{}{}/{}/{}/{}-{}.jar",
        base, group, artifact, version, artifact, version
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_mojang_manifest_entry() {
        // Mojang 使用 releaseTime（camelCase），字段名不匹配会导致版本列表解析失败
        let json = r#"{
            "id":"1.20.1",
            "type":"release",
            "url":"https://example.com/1.20.1.json",
            "time":"2023-06-23T15:12:40+00:00",
            "releaseTime":"2023-06-23T15:12:40+00:00"
        }"#;
        let entry: VersionEntry = serde_json::from_str(json).unwrap();
        assert_eq!(entry.release_time, "2023-06-23T15:12:40+00:00");
    }

    #[test]
    fn test_library_url() {
        let lib = Library {
            name: "com.mojang:patchy:1.1".to_string(),
            downloads: None,
            rules: vec![],
            natives: HashMap::new(),
        };
        let url = library_download_url(&lib).unwrap();
        assert_eq!(
            url,
            "https://libraries.minecraft.net/com/mojang/patchy/1.1/patchy-1.1.jar"
        );
    }

    #[test]
    fn test_library_rules() {
        let linux_only = Library {
            name: "org.example:native:1.0".to_string(),
            downloads: None,
            rules: vec![LibraryRule {
                action: "allow".to_string(),
                os: Some(LibraryOs {
                    name: "linux".to_string(),
                }),
            }],
            natives: HashMap::new(),
        };
        assert!(library_allowed(&linux_only, "linux"));
        assert!(!library_allowed(&linux_only, "windows"));

        let not_windows = Library {
            name: "org.example:lib:1.0".to_string(),
            downloads: None,
            rules: vec![LibraryRule {
                action: "disallow".to_string(),
                os: Some(LibraryOs {
                    name: "windows".to_string(),
                }),
            }],
            natives: HashMap::new(),
        };
        assert!(library_allowed(&not_windows, "linux"));
        assert!(!library_allowed(&not_windows, "windows"));
    }

    #[test]
    fn test_parse_fcl_announcement() {
        let json = r#"{
            "id": 11,
            "significant": true,
            "outdated": false,
            "minVersion": -1,
            "maxVersion": -1,
            "specificLang": [],
            "title": [
                {"lang": "en", "text": "News"},
                {"lang": "zh_CN", "text": "公告"}
            ],
            "date": "2026.06.28",
            "content": [
                {"lang": "en", "text": "English content"},
                {"lang": "zh_CN", "text": "中文内容"}
            ]
        }"#;
        let announcement: Announcement = serde_json::from_str(json).unwrap();
        assert_eq!(announcement.display_title("zh_CN"), "公告");
        assert_eq!(announcement.display_content("en_US"), "English content");
        assert!(announcement.should_display(100, "zh_CN"));
    }
}
