//! The few GitHub REST calls the relay makes, on the crash repository.

use serde::Deserialize;
use serde_json::json;

const API: &str = "https://api.github.com";

pub struct GitHub {
    api: String,
    http: reqwest::Client,
    token: String,
    /// "owner/name"
    repo: String,
}

#[derive(Deserialize)]
pub struct Issue {
    pub number: u64,
    pub state: String,
}

#[derive(Deserialize)]
struct Search {
    items: Vec<Issue>,
}

impl GitHub {
    pub fn new(token: String, repo: String) -> Self {
        Self::build(API.to_string(), token, repo)
    }

    #[cfg(test)]
    pub fn with_base_url(api: String, token: String, repo: String) -> Self {
        Self::build(api, token, repo)
    }

    fn build(api: String, token: String, repo: String) -> Self {
        let http = reqwest::Client::builder()
            .user_agent("meridian-crash-relay")
            .timeout(std::time::Duration::from_secs(20))
            .build()
            .expect("an HTTP client");
        Self {
            api,
            http,
            token,
            repo,
        }
    }

    fn request(&self, method: reqwest::Method, path: &str) -> reqwest::RequestBuilder {
        self.http
            .request(method, format!("{}{path}", self.api))
            .bearer_auth(&self.token)
            .header("Accept", "application/vnd.github+json")
            .header("X-GitHub-Api-Version", "2022-11-28")
    }

    async fn send<T: for<'de> Deserialize<'de>>(
        &self,
        req: reqwest::RequestBuilder,
    ) -> Result<T, String> {
        let resp = req.send().await.map_err(|e| format!("GitHub: {e}"))?;
        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            return Err(format!(
                "GitHub answered {status}: {}",
                body.chars().take(300).collect::<String>()
            ));
        }
        resp.json::<T>()
            .await
            .map_err(|e| format!("GitHub reply: {e}"))
    }

    /// A new issue; its number.
    pub async fn create_issue(
        &self,
        title: &str,
        body: &str,
        labels: &[&str],
    ) -> Result<u64, String> {
        let req = self
            .request(
                reqwest::Method::POST,
                &format!("/repos/{}/issues", self.repo),
            )
            .json(&json!({ "title": title, "body": body, "labels": labels }));
        Ok(self.send::<Issue>(req).await?.number)
    }

    pub async fn comment(&self, number: u64, body: &str) -> Result<(), String> {
        let req = self
            .request(
                reqwest::Method::POST,
                &format!("/repos/{}/issues/{number}/comments", self.repo),
            )
            .json(&json!({ "body": body }));
        self.send::<serde_json::Value>(req).await.map(|_| ())
    }

    pub async fn issue(&self, number: u64) -> Result<Issue, String> {
        let req = self.request(
            reqwest::Method::GET,
            &format!("/repos/{}/issues/{number}", self.repo),
        );
        self.send::<Issue>(req).await
    }

    /// Open a closed issue again, marked as come back.
    pub async fn reopen(&self, number: u64) -> Result<(), String> {
        let req = self
            .request(
                reqwest::Method::PATCH,
                &format!("/repos/{}/issues/{number}", self.repo),
            )
            .json(&json!({ "state": "open" }));
        self.send::<serde_json::Value>(req).await?;
        let req = self
            .request(
                reqwest::Method::POST,
                &format!("/repos/{}/issues/{number}/labels", self.repo),
            )
            .json(&json!({ "labels": ["regression"] }));
        self.send::<serde_json::Value>(req).await.map(|_| ())
    }

    /// The issue whose title holds `signature`, if the relay filed one
    /// before (when its own record of it was lost).
    pub async fn find_by_signature(&self, signature: &str) -> Result<Option<u64>, String> {
        let q = format!("repo:{} is:issue in:title \"{signature}\"", self.repo);
        let req = self
            .request(reqwest::Method::GET, "/search/issues")
            .query(&[("q", q.as_str())]);
        Ok(self
            .send::<Search>(req)
            .await?
            .items
            .first()
            .map(|i| i.number))
    }

    /// The issue's state ("open" or "closed").
    pub async fn state_of(&self, number: u64) -> Result<String, String> {
        Ok(self.issue(number).await?.state)
    }
}
