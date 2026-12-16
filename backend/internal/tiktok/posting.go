package tiktok

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"unicode/utf16"
)

const (
	SelfOnly         = "SELF_ONLY"
	PublicToEveryone = "PUBLIC_TO_EVERYONE"
	MaxVideoSize     = 4_000_000_000
)

type Creator struct {
	CreatorUsername         string   `json:"creator_username"`
	CreatorNickname         string   `json:"creator_nickname"`
	CreatorAvatarURL        string   `json:"creator_avatar_url"`
	PrivacyLevelOptions     []string `json:"privacy_level_options"`
	CommentDisabled         bool     `json:"comment_disabled"`
	DuetDisabled            bool     `json:"duet_disabled"`
	StitchDisabled          bool     `json:"stitch_disabled"`
	MaxVideoPostDurationSec int      `json:"max_video_post_duration_sec"`
}

type Post struct {
	Title              string `json:"title"`
	PrivacyLevel       string `json:"privacy_level"`
	DisableComment     bool   `json:"disable_comment"`
	DisableDuet        bool   `json:"disable_duet"`
	DisableStitch      bool   `json:"disable_stitch"`
	BrandOrganicToggle bool   `json:"brand_organic_toggle"`
	BrandContentToggle bool   `json:"brand_content_toggle"`
	IsAIGC             bool   `json:"is_aigc"`
}

type Upload struct {
	PublishID string `json:"publish_id"`
	UploadURL string `json:"upload_url"`
}

type Result struct {
	Status        string `json:"status"`
	FailReason    string `json:"fail_reason,omitempty"`
	UploadedBytes *int64 `json:"uploaded_bytes,omitempty"`
}

func (c *Client) publish(ctx context.Context, path, accessToken string, request, response any) error {
	if accessToken == "" {
		return &Error{Code: "access_token_invalid"}
	}
	payload, err := json.Marshal(request)
	if err != nil {
		return &Error{Code: "invalid_param"}
	}
	body, status, err := c.request(ctx, "post/publish/"+path, "application/json; charset=UTF-8", accessToken, payload)
	if err != nil {
		return err
	}
	// The creator endpoint can return HTTP 200 for quota and ban errors.
	var result struct {
		Data  json.RawMessage `json:"data"`
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if json.Unmarshal(body, &result) != nil || status != http.StatusOK || result.Error.Code != "ok" {
		return apiError(status, result.Error.Code)
	}
	if json.Unmarshal(result.Data, response) != nil {
		return apiError(status, "")
	}
	return nil
}

func (c *Client) CreatorInfo(ctx context.Context, accessToken string) (Creator, error) {
	// Missing interaction permissions should never grant additional options.
	creator := Creator{CommentDisabled: true, DuetDisabled: true, StitchDisabled: true}
	if err := c.publish(ctx, "creator_info/query/", accessToken, struct{}{}, &creator); err != nil {
		return Creator{}, err
	}
	if creator.CreatorUsername == "" || creator.CreatorNickname == "" ||
		creator.MaxVideoPostDurationSec <= 0 || creator.PrivacyLevelOptions == nil {
		return Creator{}, apiError(http.StatusOK, "")
	}
	return creator, nil
}

// The service separately checks audit status, consent and fresh creator permissions.
func (post Post) ValidForUpload(size int64) bool {
	if size <= 0 || size > MaxVideoSize || len(utf16.Encode([]rune(post.Title))) > 2200 {
		return false
	}
	switch post.PrivacyLevel {
	case PublicToEveryone, "MUTUAL_FOLLOW_FRIENDS":
		return true
	case SelfOnly, "FOLLOWER_OF_CREATOR":
		return !post.BrandContentToggle
	default:
		return false
	}
}

// UploadChunkSize is shared by both upload paths and the desktop response.
// Larger files use 8 MiB chunks with the remainder in the last PUT.
func UploadChunkSize(size int64) int64 {
	if size <= 16<<20 {
		return size
	}
	return 8 << 20
}

func (c *Client) Init(ctx context.Context, accessToken string, post Post, size int64) (Upload, error) {
	if !post.ValidForUpload(size) {
		return Upload{}, &Error{Code: "invalid_param"}
	}
	return c.initVideo(ctx, accessToken, size, &post)
}

func (c *Client) InitDraft(ctx context.Context, accessToken string, size int64) (Upload, error) {
	if size <= 0 || size > MaxVideoSize {
		return Upload{}, &Error{Code: "invalid_param"}
	}
	return c.initVideo(ctx, accessToken, size, nil)
}

func (c *Client) initVideo(ctx context.Context, accessToken string, size int64, post *Post) (Upload, error) {
	chunkSize := UploadChunkSize(size)
	request := map[string]any{
		"source_info": map[string]any{
			"source": "FILE_UPLOAD", "video_size": size, "chunk_size": chunkSize,
			// TikTok merges the remainder into the final chunk.
			"total_chunk_count": size / chunkSize,
		},
	}
	path := "inbox/video/init/"
	if post != nil {
		path = "video/init/"
		request["post_info"] = post
	}
	var upload Upload
	if err := c.publish(ctx, path, accessToken, request, &upload); err != nil {
		return Upload{}, err
	}
	if upload.PublishID == "" || !validUploadURL(upload.UploadURL) {
		return Upload{}, apiError(http.StatusOK, "")
	}
	return upload, nil
}

// Regional endpoints include upload.us.tiktokapis.com. Preserve the exact
// signed URL for the client, including its path, escaping and query order.
func validUploadURL(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" || u.User != nil || strings.Contains(raw, "#") ||
		(u.Port() != "" && u.Port() != "443") || strings.HasSuffix(u.Host, ":") {
		return false
	}
	host := strings.ToLower(u.Hostname())
	return strings.HasSuffix(host, ".tiktokapis.com") && !strings.HasPrefix(host, ".") &&
		!strings.Contains(host, "..") && u.Path != "" && u.RawQuery != ""
}

func (c *Client) Status(ctx context.Context, accessToken, publishID string) (Result, error) {
	var data struct {
		Status        string          `json:"status"`
		FailReason    string          `json:"fail_reason"`
		UploadedBytes json.RawMessage `json:"uploaded_bytes"`
	}
	if err := c.publish(ctx, "status/fetch/", accessToken, map[string]string{"publish_id": publishID}, &data); err != nil {
		return Result{}, err
	}
	result := Result{Status: data.Status, FailReason: data.FailReason}
	// Malformed progress must neither hide the outcome nor imply zero bytes.
	var n *int64
	if json.Unmarshal(data.UploadedBytes, &n) == nil && n != nil && *n >= 0 && *n <= MaxVideoSize {
		result.UploadedBytes = n
	}
	switch result.Status {
	case "PROCESSING_UPLOAD", "SEND_TO_USER_INBOX", "PUBLISH_COMPLETE":
		result.FailReason = ""
	case "FAILED":
		switch result.FailReason {
		case "file_format_check_failed", "duration_check_failed", "frame_rate_check_failed",
			"picture_size_check_failed", "internal", "publish_cancelled", "auth_removed",
			"spam_risk_too_many_posts", "spam_risk_too_many_pending_share", "spam_risk_user_banned_from_posting",
			"spam_risk_text", "spam_risk":
		default:
			result.FailReason = "unknown"
		}
	default:
		return Result{}, apiError(http.StatusOK, "")
	}
	return result, nil
}
