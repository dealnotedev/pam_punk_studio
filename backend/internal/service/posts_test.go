package service

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"

	"pampunk.studio/tiktok/internal/tiktok"
)

const (
	postBody = `{"attempt_id":"` + attemptID + `","video_size":45678,"duration_ms":60000,"consent":true,` +
		`"post_info":{"privacy_level":"SELF_ONLY","title":"Private caption","disable_comment":false,` +
		`"disable_stitch":true,"disable_duet":true,"brand_content_toggle":false,"brand_organic_toggle":true,"is_aigc":true}}`
	postPath  = "/v1/posts/" + attemptID
	draftBody = `{"attempt_id":"` + attemptID + `","video_size":45678,"duration_ms":600000,"consent":true}`
)

func TestPublicAccountCanSendDraftWithoutDirectPost(t *testing.T) {
	f := newFixture(t)
	p := f.provider
	p.grant.Scope += ",video.upload"
	p.creator.PrivacyLevelOptions = []string{"PUBLIC_TO_EVERYONE", "SELF_ONLY"}
	bearer, _ := f.login()
	reply := f.call("POST", "/v1/posts/drafts", bearer, draftBody, 200)
	if !reflect.DeepEqual(reply, map[string]any{"upload_url": signedURL, "chunk_size": float64(45678)}) ||
		p.queries != 0 || p.drafts != 1 || p.draftSize != 45678 || p.usedToken != p.grant.AccessToken || len(p.posts) != 0 {
		t.Fatal("an inbox upload must be independent of Direct Post settings and the creator duration limit")
	}
	f.call("POST", "/v1/posts/drafts", bearer, draftBody, 409)
	f.call("POST", "/v1/posts", bearer, postBody, 409)
	if got := boundedStatus(f, bearer); got["status"] != "SEND_TO_USER_INBOX" || p.drafts != 1 {
		t.Fatal("expected a single draft delivery")
	}
	p.draftResult.Status = "PUBLISH_COMPLETE"
	if got := boundedStatus(f, bearer); got["status"] != "PUBLISH_COMPLETE" {
		t.Fatal("inbox delivery must not hide a later publication")
	}
}

func TestDraftRequiresConsentAndRejectsPublishingSettings(t *testing.T) {
	f := newFixture(t)
	f.provider.grant.Scope += ",video.upload"
	bearer, _ := f.login()
	f.call("POST", "/v1/posts/drafts", "", draftBody, 401)
	f.call("POST", "/v1/posts/drafts", bearer, postBody, 400)
	f.call("POST", "/v1/posts", bearer, draftBody, 400)
	for _, bad := range [][2]string{
		{attemptID, "short"}, {":45678", ":0"}, {":45678", ":4000000001"},
		{":600000", ":0"}, {":600000", ":600001"}, {`"consent":true`, `"consent":false`},
		{`,"consent":true`, ""}, {`"consent":true`, `"consent":true,"post_info":null`},
	} {
		f.call("POST", "/v1/posts/drafts", bearer, strings.Replace(draftBody, bad[0], bad[1], 1), 400)
	}
	if f.provider.drafts != 0 || len(f.provider.posts) != 0 || f.provider.queries != 0 {
		t.Fatal("invalid requests reached TikTok")
	}
	f.call("GET", postPath, bearer, "", 404)
}

func TestDraftReportsPendingShareLimit(t *testing.T) {
	const limit = "spam_risk_too_many_pending_share"
	f := newFixture(t)
	f.provider.grant.Scope += ",video.upload"
	bearer, _ := f.login()
	f.provider.initErr = &tiktok.Error{Code: limit}
	if got := f.call("POST", "/v1/posts/drafts", bearer, draftBody, 403); got["error"] != limit {
		t.Fatal("expected the draft limit")
	}
	if got := boundedStatus(f, bearer); got["status"] != "FAILED" || got["fail_reason"] != limit {
		t.Fatal("lost the initialization failure after a status check")
	}
}

func TestInitReportsWhichPermissionWasRevoked(t *testing.T) {
	for _, tc := range []struct{ path, body, code string }{
		{"/v1/posts", postBody, "publish_scope_required"},
		{"/v1/posts/drafts", draftBody, "upload_scope_required"},
	} {
		f := newFixture(t)
		f.provider.grant.Scope += ",video.upload"
		bearer, _ := f.login()
		f.provider.initErr = &tiktok.Error{Code: "scope_not_authorized"}
		if got := f.call("POST", tc.path, bearer, tc.body, 403); got["error"] != tc.code {
			t.Fatalf("%s lost the permission required by this action", tc.path)
		}
		if got := boundedStatus(f, bearer); got["fail_reason"] != tc.code {
			t.Fatal("recovered permission error did not match the original response")
		}
	}
}

func TestInvalidPostsDoNotReachTikTok(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", "/v1/posts", "", postBody, 401)
	for _, bad := range [][2]string{
		{attemptID, "short"}, {":45678", ":0"}, {":45678", ":4000000001"}, {":60000", ":-1"},
		{`"consent":true,`, ""}, {`"consent":true`, `"consent":false`},
		{"SELF_ONLY", "PUBLIC_TO_EVERYONE"}, {`"privacy_level":"SELF_ONLY",`, ""},
		{"SELF_ONLY", "MUTUAL_FOLLOW_FRIENDS"}, {"SELF_ONLY", "FOLLOWER_OF_CREATOR"},
		{`"consent":true`, `"consent":true,"audited":true`},
		{`"brand_content_toggle":false`, `"brand_content_toggle":true`},
		{"Private caption", strings.Repeat("🐈", 1101)},
		{`"title":`, `"source_info":{"source":"PULL_FROM_URL"},"title":`},
	} {
		f.call("POST", "/v1/posts", bearer, strings.Replace(postBody, bad[0], bad[1], 1), 400)
	}
	if len(f.provider.posts) != 0 || f.provider.queries != 0 {
		t.Fatal("invalid settings or missing consent reached TikTok")
	}
	f.call("GET", "/v1/posts/short", bearer, "", 400)
	f.call("GET", postPath, bearer, "", 404)
}

func TestUnauditedProfileBecomesPublic(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	profile := f.call("GET", "/v1/creator", bearer, "", 200)
	if profile["audited"] != false {
		t.Fatal("private-only mode was not advertised")
	}
	f.provider.creator.PrivacyLevelOptions = []string{"PUBLIC_TO_EVERYONE", "SELF_ONLY"}
	resp := f.call("POST", "/v1/posts", bearer, postBody, 403)
	if resp["error"] != "unaudited_client_can_only_post_to_private_accounts" || len(f.provider.posts) != 0 {
		t.Fatal("an unaudited client must check the account even for a private post")
	}
}

func TestAuditedAudienceAndBranding(t *testing.T) {
	for _, tc := range []struct {
		audience          string
		ownBrand, branded bool
		status            int
	}{
		{"SELF_ONLY", true, false, 200},
		{"SELF_ONLY", true, true, 400},
		{"FOLLOWER_OF_CREATOR", true, false, 200},
		{"FOLLOWER_OF_CREATOR", false, true, 400},
		{"MUTUAL_FOLLOW_FRIENDS", false, true, 200},
		{"PUBLIC_TO_EVERYONE", false, false, 200},
		{"PUBLIC_TO_EVERYONE", true, true, 200},
		{"UNKNOWN", false, false, 400},
	} {
		t.Run(fmt.Sprintf("%s/own=%t/branded=%t", tc.audience, tc.ownBrand, tc.branded), func(t *testing.T) {
			f := newFixtureWithAudit(t, true)
			f.provider.creator.PrivacyLevelOptions = []string{tc.audience}
			bearer, _ := f.login()
			profile := f.call("GET", "/v1/creator", bearer, "", 200)
			if profile["audited"] != true || !reflect.DeepEqual(profile["privacy_level_options"], []any{tc.audience}) {
				t.Fatal("missing audit mode or altered creator options")
			}
			body := fmt.Sprintf(`{"attempt_id":%q,"video_size":123,"duration_ms":2000,"consent":true,`+
				`"post_info":{"privacy_level":%q,"brand_organic_toggle":%t,"brand_content_toggle":%t}}`,
				attemptID, tc.audience, tc.ownBrand, tc.branded)
			f.call("POST", "/v1/posts", bearer, body, tc.status)
			if tc.status != 200 {
				if len(f.provider.posts) != 0 {
					t.Fatal("invalid audience or disclosure reached TikTok")
				}
				return
			}
			if len(f.provider.posts) != 1 {
				t.Fatal("expected exactly one post")
			}
			post := f.provider.posts[0]
			if post.PrivacyLevel != tc.audience || post.BrandContentToggle != tc.branded || post.BrandOrganicToggle != tc.ownBrand {
				t.Fatal("audience or commercial disclosure changed")
			}
		})
	}
}

func TestAuditedPostRequiresAudienceToRemainAvailable(t *testing.T) {
	f := newFixtureWithAudit(t, true)
	f.provider.creator.PrivacyLevelOptions = []string{"PUBLIC_TO_EVERYONE", "SELF_ONLY"}
	bearer, _ := f.login()
	f.call("GET", "/v1/creator", bearer, "", 200)
	f.provider.creator.PrivacyLevelOptions = []string{"SELF_ONLY"}
	body := strings.Replace(postBody, "SELF_ONLY", "PUBLIC_TO_EVERYONE", 1)
	resp := f.call("POST", "/v1/posts", bearer, body, 409)
	if resp["error"] != "creator_settings_changed" || len(f.provider.posts) != 0 {
		t.Fatal("changed audience must require new consent")
	}
}

func TestLargeUploadReturnsChunkSizeToDesktop(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	body := strings.Replace(postBody, ":45678", ":4000000000", 1)
	reply := f.call("POST", "/v1/posts", bearer, body, 200)
	if f.provider.size != 4_000_000_000 || len(f.provider.posts) != 1 ||
		!reflect.DeepEqual(reply, map[string]any{"upload_url": signedURL, "chunk_size": float64(8 << 20)}) {
		t.Fatal("incorrect multipart initialization")
	}
}

func TestStatusDistinguishesUnknownAndZeroBytes(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	got := f.call("GET", postPath, bearer, "", 200)
	if _, exists := got["uploaded_bytes"]; exists {
		t.Fatal("missing byte count was reported as known")
	}
	for _, n := range []int64{0, 12000, 45678} {
		f.provider.result.UploadedBytes = &n
		got = f.call("GET", postPath, bearer, "", 200)
		if got["uploaded_bytes"] != float64(n) || got["status"] != "PROCESSING_UPLOAD" {
			t.Fatalf("processing status lost progress or assumed completion: %v", got)
		}
	}
}

func TestLegacyZeroByteUploadStopsPollingAndCanStillComplete(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	f.provider.result.UploadedBytes = new(int64(0))
	f.now = f.now.Add(119 * time.Second)
	f.call("GET", postPath, bearer, "", 200)
	f.now = f.now.Add(time.Second)
	for range 2 {
		if got := f.call("GET", postPath, bearer, "", 409); got["error"] != "status_expired" {
			t.Fatal("legacy clients need a warning that keeps the attempt available")
		}
	}
	f.call("POST", "/v1/posts", bearer, postBody, 409)
	f.provider.result = tiktok.Result{Status: "PUBLISH_COMPLETE"}
	if got := f.call("GET", postPath, bearer, "", 200); got["status"] != "PUBLISH_COMPLETE" || len(f.provider.posts) != 1 {
		t.Fatal("a late success must be reachable without a second initialization")
	}
}

func TestLegacyExpiryRequiresExplicitZeroAndPreservesLateResults(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	f.provider.result.UploadedBytes = new(int64(0))
	f.now = f.now.Add(time.Hour + 59*time.Second)
	f.call("GET", postPath, bearer, "", 409)
	f.now = f.now.Add(time.Second)
	got := f.call("GET", postPath, bearer, "", 200)
	if got["status"] != "FAILED" || got["fail_reason"] != "upload_expired" {
		t.Fatalf("an expired empty upload kept the legacy client blocked: %v", got)
	}
	for _, count := range []*int64{nil, new(int64(12000)), new(int64(45678))} {
		f.provider.result.UploadedBytes = count
		if got := f.call("GET", postPath, bearer, "", 409); got["error"] != "status_expired" {
			t.Fatal("the upload window alone cannot establish a failed publication")
		}
	}
	f.provider.result = tiktok.Result{Status: "PUBLISH_COMPLETE"}
	if got := f.call("GET", postPath, bearer, "", 200); got["status"] != "PUBLISH_COMPLETE" {
		t.Fatal("legacy expiration must not hide TikTok's final result")
	}
}

func boundedStatus(f *fixture, bearer string) map[string]any {
	f.t.Helper()
	r := httptest.NewRequest("GET", postPath, nil)
	r.Header.Set("Authorization", "Bearer "+bearer)
	r.Header.Set("X-Pam-Status-Mode", "bounded")
	w := httptest.NewRecorder()
	f.api.ServeHTTP(w, r)
	var got map[string]any
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil {
		f.t.Fatalf("unexpected status response: %d %s", w.Code, w.Body)
	}
	return got
}

func TestBoundedClientCanReconcileAfterLegacyPause(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	f.now = f.now.Add(40 * time.Minute)
	f.provider.result.UploadedBytes = new(int64(0))
	f.call("GET", postPath, bearer, "", 409)
	got := boundedStatus(f, bearer)
	if got["status"] != "PROCESSING_UPLOAD" || got["uploaded_bytes"] != float64(0) {
		t.Fatalf("lost the retry offset on a slow upload: %v", got)
	}
	f.provider.result.UploadedBytes = new(int64(45678))
	f.call("GET", postPath, bearer, "", 200)
	f.now = f.now.Add(22 * time.Minute)
	got = boundedStatus(f, bearer)
	if got["status"] != "PROCESSING_UPLOAD" || got["uploaded_bytes"] != float64(45678) {
		t.Fatal("a late manual check must retain the confirmed offset")
	}
}

func TestCreatorSettingsRecheckedBeforeInit(t *testing.T) {
	f := newFixture(t)
	p := f.provider
	bearer, _ := f.login()
	f.call("GET", "/v1/creator", bearer, "", 200)
	initial := p.creator
	p.creator.CommentDisabled = true
	f.call("POST", "/v1/posts", bearer, postBody, 409)
	p.creator = initial
	p.creator.PrivacyLevelOptions = []string{"MUTUAL_FOLLOW_FRIENDS"}
	f.call("POST", "/v1/posts", bearer, postBody, 409)
	p.creator = initial
	for _, change := range [][2]string{
		{"60000", "60001"},
		{`"disable_duet":true`, `"disable_duet":false`},
		{`"disable_stitch":true`, `"disable_stitch":false`},
	} {
		resp := f.call("POST", "/v1/posts", bearer, strings.Replace(postBody, change[0], change[1], 1), 409)
		if resp["error"] != "creator_settings_changed" {
			t.Fatal("expected changed creator settings")
		}
	}
	p.creatorErr = &tiktok.Error{Code: "spam_risk_too_many_posts", HTTPStatus: 200}
	if got := f.call("POST", "/v1/posts", bearer, postBody, 403); got["error"] != "spam_risk_too_many_posts" {
		t.Fatal("quota not reported")
	}
	if len(p.posts) != 0 || p.queries != 7 {
		t.Fatal("creator settings were ignored")
	}
	p.creatorErr = nil
	minimal := `{"attempt_id":"` + attemptID + `","video_size":1,"duration_ms":5000,"consent":true,"post_info":{"privacy_level":"SELF_ONLY"}}`
	f.call("POST", "/v1/posts", bearer, minimal, 200)
	if len(p.posts) != 1 || !p.posts[0].DisableComment || !p.posts[0].DisableDuet || !p.posts[0].DisableStitch {
		t.Fatal("omitted settings enabled interactions")
	}
}

func TestExactlyOneInitializationPerAttempt(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	p := f.provider
	results := make(chan int, 2)
	for range 2 {
		go func() { results <- request(f.api, "POST", "/v1/posts", bearer, postBody).Code }()
	}
	first, second := <-results, <-results
	if !((first == 200 && second == 409) || (first == 409 && second == 200)) || len(p.posts) != 1 {
		t.Fatalf("simultaneous starts returned %d and %d with %d upstream calls", first, second, len(p.posts))
	}
	want := tiktok.Post{Title: "Private caption", PrivacyLevel: "SELF_ONLY", DisableDuet: true, DisableStitch: true, BrandOrganicToggle: true, IsAIGC: true}
	if p.posts[0] != want || p.size != 45678 || p.usedToken != p.grant.AccessToken {
		t.Fatal("submitted settings changed")
	}
	if got := f.call("POST", "/v1/posts", bearer, postBody, 409); got["error"] != "duplicate_attempt" {
		t.Fatal("duplicate accepted")
	}
}

func TestRecoveryAndIsolation(t *testing.T) {
	f := newFixture(t)
	p := f.provider
	first, alice := f.login()
	reply := f.call("POST", "/v1/posts", first, postBody, 200)
	if !reflect.DeepEqual(reply, map[string]any{"upload_url": signedURL, "chunk_size": float64(45678)}) {
		t.Fatal("unexpected upload response")
	}
	p.grant.OpenID = "other-account"
	p.grant.AccessToken = "other-access"
	other, bob := f.login()
	if alice == bob {
		t.Fatal("shared account identifier")
	}
	f.call("GET", postPath, other, "", 404)
	if p.polls != 0 {
		t.Fatal("cross-account status queried")
	}
	if err := f.api.store.Close(); err != nil {
		t.Fatal(err)
	}
	f.start()
	p.grant.OpenID = "private-owner-id"
	p.grant.AccessToken = "reconnected-access"
	second, reconnected := f.login()
	if alice != reconnected || second == first {
		t.Fatal("account or session did not rotate correctly")
	}
	f.call("GET", postPath, first, "", 401)
	if got := f.call("GET", postPath, second, "", 200); got["status"] != "PROCESSING_UPLOAD" || p.publishID != "provider-id" || p.usedToken != "reconnected-access" {
		t.Fatal("did not resume the original post")
	}
	p.result = tiktok.Result{Status: "PUBLISH_COMPLETE"}
	for range 2 {
		if got := f.call("GET", postPath, second, "", 200); got["status"] != "PUBLISH_COMPLETE" {
			t.Fatal("missing completion")
		}
	}
	if p.polls != 2 || len(p.posts) != 1 {
		t.Fatal("failed to cache completion or posted twice")
	}
	f.call("POST", "/v1/posts", second, postBody, 409)
	f.call("DELETE", "/v1/session", second, "", 204)
	if p.revoked != "reconnected-access" {
		t.Fatal("wrong token revoked")
	}
	f.call("GET", "/v1/creator", second, "", 401)
	f.call("GET", "/v1/creator", other, "", 200)
	if p.usedToken != "other-access" {
		t.Fatal("disconnect affected another account")
	}
	again, _ := f.login()
	f.call("GET", postPath, again, "", 404)
}

func TestInitFailureRetainsAttemptAndHidesDetails(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.provider.initErr = errors.New("fake-access-value")
	f.call("POST", "/v1/posts", bearer, postBody, 502)
	f.call("POST", "/v1/posts", bearer, postBody, 409)
	got := f.call("GET", postPath, bearer, "", 200)
	if got["status"] != "FAILED" || got["fail_reason"] != "upstream_error" || f.provider.polls != 0 || len(f.provider.posts) != 1 {
		t.Fatal("ambiguous initialization was retried or leaked upstream details")
	}
}

func TestUncertainStatusAndExpiration(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	p := f.provider
	p.statusErr = &tiktok.Error{Code: "rate_limit_exceeded"}
	f.call("GET", postPath, bearer, "", 429)
	p.statusErr = &tiktok.Error{Code: "invalid_publish_id"}
	f.call("GET", postPath, bearer, "", 502)
	f.now = f.now.Add(time.Hour)
	for range 2 {
		got := f.call("GET", postPath, bearer, "", 200)
		if got["status"] != "FAILED" || got["fail_reason"] != "upload_expired" {
			t.Fatal("missing expiration result")
		}
	}
	if p.polls != 3 || len(p.posts) != 1 {
		t.Fatal("expired attempt was retried")
	}
}

func TestInterruptedInitSurvivesRestart(t *testing.T) {
	f := newFixture(t)
	bearer, account := f.login()
	if ok, err := f.api.store.reserve(account, attemptID, f.now); !ok || err != nil {
		t.Fatal(err)
	}
	if err := f.api.store.Close(); err != nil {
		t.Fatal(err)
	}
	f.start()
	if got := f.call("GET", postPath, bearer, "", 200); got["fail_reason"] != "initialization_interrupted" {
		t.Fatal("interrupted initialization treated as accepted")
	}
	f.call("POST", "/v1/posts", bearer, postBody, 409)
	if len(f.provider.posts) != 0 || f.provider.polls != 0 {
		t.Fatal("interrupted attempt contacted TikTok")
	}
}

func TestDisconnectWithRevokedOrUnavailableAccount(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	f.provider.revokeErr = errors.New("fake-access-value")
	f.call("DELETE", "/v1/session", bearer, "", 502)
	f.provider.revokeErr = &tiktok.Error{Code: "access_token_invalid"}
	f.call("DELETE", "/v1/session", bearer, "", 204)
	f.call("GET", "/v1/creator", bearer, "", 401)
}
