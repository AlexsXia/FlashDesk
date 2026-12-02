pub const APP_NAME: &str = "FlashDesk";

/// Applies the FlashDesk brand unless a custom client config already set a name.
pub fn apply() {
    {
        let mut app_name = hbb_common::config::APP_NAME.write().unwrap();
        if app_name.as_str() == "RustDesk" {
            *app_name = APP_NAME.to_owned();
        }
    }
    #[cfg(target_os = "macos")]
    {
        *hbb_common::config::ORG.write().unwrap() = "com.xiashisong".to_owned();
    }
}
