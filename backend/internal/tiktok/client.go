// Package tiktok implements the server side of Login Kit and the Content Posting API.
// Credentials, upstream response bodies and transport errors stay private.
package tiktok

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const apiBase = "https://open.tiktokapis.com/v2/"

type Client struct {
	key, secret string
	baseURL     string
	http        *http.Client
}

// New uses TikTok's API origin even when a custom transport is provided.
func New(clientKey, clientSecret string, httpClient *http.Client) *Client {
	h := &http.Client{Timeout: 15 * time.Second}
	if httpClient != nil {
		h.Transport = httpClient.Transport
		if httpClient.Timeout > 0 {
			h.Timeout = httpClient.Timeout
		}
	}
	// A 307/308 could otherwise forward the OAuth form, including client_secret.
	h.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	return &Client{key: clientKey, secret: clientSecret, baseURL: apiBase, http: h}
}

type Error struct {
	Code       string
	HTTPStatus int
}

func (e *Error) Error() string { return e.Code }

func ErrorCode(err error) string {
	var upstream *Error
	if errors.As(err, &upstream) {
		return upstream.Code
	}
	return "upstream_error"
}

// Return only recognized machine codes. TikTok descriptions may contain
// credentials, user content, or other request-specific values.
func apiError(status int, code string) error {
	switch {
	case status == http.StatusTooManyRequests:
		code = "rate_limit_exceeded"
	case status >= 500:
		code = "upstream_unavailable"
	case status >= 300 && status < 400:
		code = "invalid_upstream_response"
	default:
		switch code {
		case "access_denied", "invalid_client", "invalid_grant", "invalid_request",
			"invalid_scope", "unauthorized_client", "unsupported_grant_type", "unsupported_response_type",
			"server_error", "temporarily_unavailable", "rate_limit_exceeded", "invalid_param",
			"scope_not_authorized", "access_token_invalid", "invalid_publish_id",
			"token_not_authorized_for_specified_publish_id", "spam_risk_too_many_posts",
			"spam_risk_too_many_pending_share", "spam_risk_user_banned_from_posting", "reached_active_user_cap",
			"unaudited_client_can_only_post_to_private_accounts", "privacy_level_option_mismatch":
		case "", "ok":
			code = "invalid_upstream_response"
		default:
			code = "upstream_error"
		}
	}
	return &Error{Code: code, HTTPStatus: status}
}

func (c *Client) request(ctx context.Context, path, contentType, bearer string, body []byte) ([]byte, int, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.baseURL+path, bytes.NewReader(body))
	if err != nil {
		return nil, 0, &Error{Code: "upstream_error"}
	}
	req.Header.Set("Content-Type", contentType)
	req.Header.Set("Accept", "application/json")
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, 0, &Error{Code: "upstream_unavailable"}
	}
	defer resp.Body.Close()
	const maxResponse = 256 << 10
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxResponse+1))
	if err != nil || len(data) > maxResponse {
		return nil, resp.StatusCode, apiError(resp.StatusCode, "")
	}
	return data, resp.StatusCode, nil
}

// Token lifetimes are seconds from issuance. Refresh returns a complete
// replacement, including a rotated refresh token and both remaining lifetimes.
type Token struct {
	OpenID           string `json:"open_id"`
	AccessToken      string `json:"access_token"`
	RefreshToken     string `json:"refresh_token"`
	Scope            string `json:"scope"`
	ExpiresIn        int64  `json:"expires_in"`
	RefreshExpiresIn int64  `json:"refresh_expires_in"`
}

func (t Token) HasScope(scope string) bool {
	for _, s := range strings.Split(t.Scope, ",") {
		if scope != "" && strings.TrimSpace(s) == scope {
			return true
		}
	}
	return false
}

func (c *Client) Exchange(ctx context.Context, code, verifier, redirectURI string) (Token, error) {
	return c.oauth(ctx, "oauth/token/", url.Values{
		"grant_type": {"authorization_code"}, "code": {code},
		"code_verifier": {verifier}, "redirect_uri": {redirectURI},
	})
}

func (c *Client) Refresh(ctx context.Context, refreshToken string) (Token, error) {
	return c.oauth(ctx, "oauth/token/", url.Values{
		"grant_type": {"refresh_token"}, "refresh_token": {refreshToken},
	})
}

func (c *Client) Revoke(ctx context.Context, accessToken string) error {
	_, err := c.oauth(ctx, "oauth/revoke/", url.Values{"token": {accessToken}})
	return err
}

func (c *Client) oauth(ctx context.Context, path string, form url.Values) (Token, error) {
	form.Set("client_key", c.key)
	form.Set("client_secret", c.secret)
	body, status, err := c.request(ctx, path, "application/x-www-form-urlencoded", "", []byte(form.Encode()))
	if err != nil {
		return Token{}, err
	}
	// Revoke returns either an empty JSON object or no content.
	if path == "oauth/revoke/" && status >= 200 && status < 300 {
		var object map[string]json.RawMessage
		if len(bytes.TrimSpace(body)) == 0 || (json.Unmarshal(body, &object) == nil && object != nil && len(object) == 0) {
			return Token{}, nil
		}
	}
	var result struct {
		Token
		Type  string `json:"token_type"`
		Error string `json:"error"`
	}
	if json.Unmarshal(body, &result) != nil || status != http.StatusOK || result.Error != "" || path == "oauth/revoke/" {
		return Token{}, apiError(status, result.Error)
	}
	if !strings.EqualFold(result.Type, "Bearer") || result.OpenID == "" || result.Scope == "" ||
		result.AccessToken == "" || result.RefreshToken == "" || result.ExpiresIn <= 0 || result.RefreshExpiresIn <= 0 {
		return Token{}, apiError(status, "")
	}
	return result.Token, nil
}
