package tiktok

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
)

func mockClient(t *testing.T, handler http.HandlerFunc) *Client {
	t.Helper()
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.RawQuery != "" {
			t.Errorf("expected POST without query parameters")
		}
		handler(w, r)
	}))
	t.Cleanup(s.Close)
	c := New("test-key", "fake&secret+", s.Client())
	c.baseURL = s.URL + "/v2/"
	return c
}

const grant = `{"open_id":"user-1","token_type":"Bearer","scope":"user.info.basic,video.publish","access_token":"access","refresh_token":"rotated","expires_in":7200,"refresh_expires_in":15552000}`

func TestOAuthGrantsAndRevocation(t *testing.T) {
	const redirect = "http://127.0.0.1:56789/callback/"
	for _, tc := range []struct {
		path     string
		fields   url.Values
		response string
		run      func(*Client) (Token, error)
	}{
		{"token", url.Values{"grant_type": {"authorization_code"}, "code": {"a+b%2Fc="}, "code_verifier": {"v-._~"}, "redirect_uri": {redirect}},
			grant, func(c *Client) (Token, error) { return c.Exchange(t.Context(), "a+b%2Fc=", "v-._~", redirect) }},
		{"token", url.Values{"grant_type": {"refresh_token"}, "refresh_token": {"original"}},
			grant, func(c *Client) (Token, error) { return c.Refresh(t.Context(), "original") }},
		{"revoke", url.Values{"token": {"access"}},
			"{}", func(c *Client) (Token, error) { return Token{}, c.Revoke(t.Context(), "access") }},
		{"revoke", url.Values{"token": {"access"}},
			"", func(c *Client) (Token, error) { return Token{}, c.Revoke(t.Context(), "access") }},
	} {
		t.Run(tc.path, func(t *testing.T) {
			tc.fields.Set("client_key", "test-key")
			tc.fields.Set("client_secret", "fake&secret+")
			c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path != "/v2/oauth/"+tc.path+"/" || r.Header.Get("Content-Type") != "application/x-www-form-urlencoded" ||
					r.Header.Get("Authorization") != "" || r.ParseForm() != nil || !reflect.DeepEqual(r.PostForm, tc.fields) {
					t.Error("wrong OAuth request")
				}
				io.WriteString(w, tc.response)
			})
			token, err := tc.run(c)
			if err != nil {
				t.Fatal(err)
			}
			if tc.path == "token" && (token.OpenID != "user-1" || token.AccessToken != "access" || token.RefreshToken != "rotated" ||
				!token.HasScope("video.publish") || !token.HasScope("user.info.basic") || token.HasScope("video") ||
				token.ExpiresIn != 7200 || token.RefreshExpiresIn != 15552000) {
				t.Fatal("incomplete grant")
			}
		})
	}
}

func TestOAuthErrorsNeverExposeGrantOrDetails(t *testing.T) {
	for _, tc := range []struct {
		status     int
		body, code string
	}{
		{200, strings.Replace(grant, "rotated", "", 1), "invalid_upstream_response"},
		{200, strings.Replace(grant, "7200", "0", 1), "invalid_upstream_response"},
		{200, strings.Replace(grant, "Bearer", "Basic", 1), "invalid_upstream_response"},
		{400, `{"error":"invalid_grant","error_description":"secret"}`, "invalid_grant"},
		{200, `{"error":"secret","error_description":"secret"}`, "upstream_error"},
		{401, grant, "invalid_upstream_response"},
	} {
		c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(tc.status)
			io.WriteString(w, tc.body)
		})
		token, err := c.Refresh(t.Context(), "before")
		if token != (Token{}) || err == nil || err.Error() != tc.code || ErrorCode(fmt.Errorf("refresh: %w", err)) != tc.code {
			t.Errorf("expected only code %s", tc.code)
		}
		if err := c.Revoke(t.Context(), "access"); err == nil {
			t.Error("malformed revoke response accepted")
		}
	}
}

func TestOAuthFormIsNeverForwarded(t *testing.T) {
	var calls atomic.Int32
	c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		http.Redirect(w, r, "/redirect", http.StatusTemporaryRedirect)
	})
	if err := c.Revoke(t.Context(), "access"); err == nil || calls.Load() != 1 {
		t.Fatal("followed a redirect or retried")
	}
}

func TestPrivatePublish(t *testing.T) {
	const signedURL = "https://upload.us.tiktokapis.com/video/?upload_id=abc&upload_token=a%2Fb%3D"
	c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer access" || r.Header.Get("Content-Type") != "application/json; charset=UTF-8" {
			t.Error("missing bearer or JSON media type")
		}
		var data, expected string
		switch r.URL.Path {
		case "/v2/post/publish/creator_info/query/":
			expected = "{}"
			data = `{"creator_username":"creator","creator_nickname":"Artist","privacy_level_options":["SELF_ONLY"],"comment_disabled":false,"stitch_disabled":true,"max_video_post_duration_sec":60}`
		case "/v2/post/publish/video/init/":
			expected = `{
				"post_info":{"title":"clip 🐈", "privacy_level":"SELF_ONLY","disable_comment":false,"disable_duet":true,
				"disable_stitch":true,"brand_content_toggle":false,"brand_organic_toggle":true,"is_aigc":false},
				"source_info":{"source":"FILE_UPLOAD","video_size":321,"chunk_size":321,"total_chunk_count":1}
			}`
			data = fmt.Sprintf(`{"publish_id":"track~01","upload_url":%q}`, signedURL)
		case "/v2/post/publish/status/fetch/":
			expected = `{"publish_id":"track~01"}`
			data = `{"status":"PUBLISH_COMPLETE","publicaly_available_post_id":[]}`
		default:
			t.Errorf("unexpected endpoint %q", r.URL.Path)
			w.WriteHeader(http.StatusNotFound)
			return
		}
		var got, want map[string]any
		if json.NewDecoder(r.Body).Decode(&got) != nil || json.Unmarshal([]byte(expected), &want) != nil || !reflect.DeepEqual(got, want) {
			t.Errorf("unexpected JSON for %s: %v", r.URL.Path, got)
		}
		fmt.Fprintf(w, `{"data":%s, "error":{"code":"ok"}}`, data)
	})
	creator, err := c.CreatorInfo(t.Context(), "access")
	if err != nil || creator.CreatorNickname != "Artist" || creator.CreatorUsername != "creator" || !creator.DuetDisabled ||
		creator.CommentDisabled || !creator.StitchDisabled || creator.MaxVideoPostDurationSec != 60 || len(creator.PrivacyLevelOptions) != 1 {
		t.Fatalf("unexpected permissions: %+v, %v", creator, err)
	}
	post := Post{Title: "clip 🐈", PrivacyLevel: "SELF_ONLY", DisableDuet: true, DisableStitch: true, BrandOrganicToggle: true}
	upload, err := c.Init(t.Context(), "access", post, 321)
	if err != nil || upload.UploadURL != signedURL || upload.PublishID != "track~01" {
		t.Fatal("invalid upload response", err)
	}
	result, err := c.Status(t.Context(), "access", upload.PublishID)
	if err != nil || result.Status != "PUBLISH_COMPLETE" || result.FailReason != "" {
		t.Fatal("private post did not complete", err)
	}
}

func TestDraftSendsOnlySourceToInbox(t *testing.T) {
	const signedURL = "https://open-upload.tiktokapis.com/video/?id=abc"
	c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v2/post/publish/inbox/video/init/" || r.Header.Get("Authorization") != "Bearer access" {
			t.Error("expected an authorized inbox upload")
		}
		var got map[string]any
		want := map[string]any{"source_info": map[string]any{
			"source": "FILE_UPLOAD", "video_size": float64(64_000_001),
			"chunk_size": float64(8 << 20), "total_chunk_count": float64(7),
		}}
		if json.NewDecoder(r.Body).Decode(&got) != nil || !reflect.DeepEqual(got, want) {
			t.Errorf("unexpected draft payload: %v", got)
		}
		fmt.Fprintf(w, `{"data":{"publish_id":"v_inbox_file~01","upload_url":%q},"error":{"code":"ok"}}`, signedURL)
	})
	upload, err := c.InitDraft(t.Context(), "access", 64_000_001)
	if err != nil || upload.UploadURL != signedURL || upload.PublishID != "v_inbox_file~01" {
		t.Fatal("invalid inbox upload response", err)
	}
}

func TestPublicPaidPartnership(t *testing.T) {
	c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Info map[string]any `json:"post_info"`
		}
		if r.URL.Path != "/v2/post/publish/video/init/" || json.NewDecoder(r.Body).Decode(&body) != nil ||
			body.Info["privacy_level"] != "PUBLIC_TO_EVERYONE" || body.Info["brand_content_toggle"] != true ||
			body.Info["brand_organic_toggle"] != true || body.Info["is_aigc"] != true {
			t.Error("unexpected public post settings")
		}
		io.WriteString(w, `{"data":{"publish_id":"track","upload_url":"https://upload.us.tiktokapis.com/video/?id=abc"},"error":{"code":"ok"}}`)
	})
	post := Post{PrivacyLevel: "PUBLIC_TO_EVERYONE", BrandOrganicToggle: true, BrandContentToggle: true, IsAIGC: true}
	if _, err := c.Init(t.Context(), "access", post, 321); err != nil {
		t.Fatal(err)
	}
}

func TestFileUploadChunkBoundaries(t *testing.T) {
	for _, tc := range []struct{ size, chunk, count int64 }{
		{1, 1, 1},
		{16 << 20, 16 << 20, 1},
		{(16 << 20) + 1, 8 << 20, 2},
		{(24 << 20) - 1, 8 << 20, 2},
		{24 << 20, 8 << 20, 3},
		{64_000_001, 8 << 20, 7},
		{64 << 20, 8 << 20, 8},
		{4_000_000_000, 8 << 20, 476},
	} {
		t.Run(fmt.Sprint(tc.size), func(t *testing.T) {
			c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
				var body struct {
					Source struct {
						Mode  string `json:"source"`
						Size  int64  `json:"video_size"`
						Chunk int64  `json:"chunk_size"`
						Count int64  `json:"total_chunk_count"`
					} `json:"source_info"`
				}
				if json.NewDecoder(r.Body).Decode(&body) != nil || body.Source.Mode != "FILE_UPLOAD" ||
					body.Source.Size != tc.size || body.Source.Chunk != tc.chunk || body.Source.Count != tc.count {
					t.Errorf("invalid upload plan: %+v", body.Source)
				}
				io.WriteString(w, `{"data":{"publish_id":"track","upload_url":"https://upload.us.tiktokapis.com/video/?id=abc"},"error":{"code":"ok"}}`)
			})
			if _, err := c.Init(t.Context(), "access", Post{PrivacyLevel: "SELF_ONLY"}, tc.size); err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestStatusReportsUploadedBytesWhenKnown(t *testing.T) {
	for _, tc := range []struct {
		data string
		want *int64
	}{
		{`{"status":"PROCESSING_UPLOAD"}`, nil},
		{`{"status":"PROCESSING_UPLOAD","uploaded_bytes":null}`, nil},
		{`{"status":"PROCESSING_UPLOAD","uploaded_bytes":0}`, new(int64(0))},
		{`{"status":"PROCESSING_UPLOAD","uploaded_bytes":8388608}`, new(int64(8 << 20))},
		{`{"status":"FAILED","uploaded_bytes":-1}`, nil},
		{`{"status":"PUBLISH_COMPLETE","uploaded_bytes":4000000001}`, nil},
		{`{"status":"PUBLISH_COMPLETE","uploaded_bytes":"0"}`, nil},
		{`{"status":"FAILED","uploaded_bytes":99999999999999999999}`, nil},
		{`{"status":"PROCESSING_UPLOAD","uploaded_bytes":0.5}`, nil},
	} {
		c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprintf(w, `{"data":%s,"error":{"code":"ok"}}`, tc.data)
		})
		result, err := c.Status(t.Context(), "access", "id")
		if err != nil || !strings.Contains(tc.data, `"status":"`+result.Status+`"`) || !reflect.DeepEqual(result.UploadedBytes, tc.want) {
			t.Errorf("unexpected uploaded byte count for %s: %v (%v)", tc.data, result.UploadedBytes, err)
		}
	}
}

func TestInvalidPostDoesNotReachTikTok(t *testing.T) {
	c := mockClient(t, func(http.ResponseWriter, *http.Request) { t.Error("unexpected upstream call") })
	for _, tc := range []struct {
		post Post
		size int64
	}{
		{Post{}, 1}, {Post{PrivacyLevel: "UNKNOWN"}, 1},
		{Post{PrivacyLevel: "FOLLOWER_OF_CREATOR", BrandContentToggle: true}, 1},
		{Post{PrivacyLevel: "SELF_ONLY", BrandContentToggle: true}, 1},
		{Post{PrivacyLevel: "SELF_ONLY", Title: strings.Repeat("🐈", 1101)}, 1},
		{Post{PrivacyLevel: "SELF_ONLY"}, 0}, {Post{PrivacyLevel: "SELF_ONLY"}, 4_000_000_001},
	} {
		if _, err := c.Init(t.Context(), "access", tc.post, tc.size); ErrorCode(err) != "invalid_param" {
			t.Error("invalid post accepted")
		}
	}
}

func TestRejectUntrustedUploadURL(t *testing.T) {
	for _, raw := range []string{"http://open-upload.tiktokapis.com/v?x", "https://tiktokapis.com/v?x",
		"https://open-upload.tiktokapis.com.evil.test/v?x", "https://evil.test@upload.tiktokapis.com/v?x",
		"https://upload.tiktokapis.com:444/v?x", "https://upload.tiktokapis.com/v?x#fragment", "https://localhost/v?x"} {
		if validUploadURL(raw) {
			t.Errorf("accepted %q", raw)
		}
	}
	if !validUploadURL("https://open-upload.tiktokapis.com:443/upload/?upload_id=x&upload_token=y") {
		t.Error("rejected documented upload endpoint")
	}
}

func TestPostingEnvelope(t *testing.T) {
	for _, tc := range []struct {
		status     int
		body, code string
	}{
		{200, `{"error":{"code":"spam_risk_user_banned_from_posting","message":"secret"}}`, "spam_risk_user_banned_from_posting"},
		{200, `{"error":{"code":"secret"}}`, "upstream_error"},
		{200, `{"data":{},"error":{"code":"ok"}}`, "invalid_upstream_response"},
		{200, `{"data":{}}`, "invalid_upstream_response"},
		{200, strings.Repeat("x", 257<<10), "invalid_upstream_response"},
		{401, `{"error":{"code":"scope_not_authorized"}}`, "scope_not_authorized"},
		{403, `{"error":{"code":"spam_risk_too_many_pending_share","message":"secret"}}`, "spam_risk_too_many_pending_share"},
		{429, "rate limit details", "rate_limit_exceeded"},
		{503, "internal details", "upstream_unavailable"},
	} {
		c := mockClient(t, func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(tc.status); io.WriteString(w, tc.body) })
		_, err := c.CreatorInfo(t.Context(), "access")
		var detail *Error
		if !errors.As(err, &detail) || detail.HTTPStatus != tc.status || detail.Code != tc.code || err.Error() != tc.code {
			t.Errorf("expected %d %s, got %v", tc.status, tc.code, err)
		}
	}
}

func TestStatusNeverReportsUnrecognizedOutcomeAsSuccess(t *testing.T) {
	for _, tc := range []struct{ status, reason, want string }{
		{"PROCESSING_UPLOAD", "private info", ""}, {"FAILED", "auth_removed", "auth_removed"},
		{"FAILED", "spam_risk_too_many_pending_share", "spam_risk_too_many_pending_share"},
		{"FAILED", "secret", "unknown"}, {"SEND_TO_USER_INBOX", "private info", ""},
		{"UNKNOWN", "", "invalid_upstream_response"},
	} {
		c := mockClient(t, func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprintf(w, `{"error":{"code":"ok"},"data":{"status":%q,"fail_reason":%q}}`, tc.status, tc.reason)
		})
		res, err := c.Status(t.Context(), "access", "id")
		if tc.want == "invalid_upstream_response" {
			if ErrorCode(err) != tc.want {
				t.Error("unexpected status accepted")
			}
		} else if err != nil || res.Status != tc.status || res.FailReason != tc.want {
			t.Errorf("unexpected status: %+v %v", res, err)
		}
	}
}

func TestCanceledRequest(t *testing.T) {
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	c := mockClient(t, func(http.ResponseWriter, *http.Request) { t.Error("canceled request was sent") })
	if _, err := c.CreatorInfo(ctx, "access"); ErrorCode(err) != "upstream_unavailable" {
		t.Error("unexpected cancellation error", err)
	}
}
