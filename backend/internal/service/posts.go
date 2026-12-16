package service

import (
	"database/sql"
	"errors"
	"net/http"
	"regexp"
	"slices"
	"time"

	"pampunk.studio/tiktok/internal/tiktok"
)

var attemptPattern = regexp.MustCompile("^[a-zA-Z0-9_-]{20,64}$")

type uploadRequest struct {
	Attempt  string `json:"attempt_id"`
	Size     int64  `json:"video_size"`
	Duration int64  `json:"duration_ms"`
	Consent  bool   `json:"consent"`
}

func (q uploadRequest) valid() bool {
	return q.Consent && attemptPattern.MatchString(q.Attempt) && q.Duration > 0 &&
		q.Size > 0 && q.Size <= tiktok.MaxVideoSize
}

type startRequest struct {
	uploadRequest
	Info tiktok.Post `json:"post_info"`
}

func (q startRequest) allowed(c tiktok.Creator) bool {
	return slices.Contains(c.PrivacyLevelOptions, q.Info.PrivacyLevel) &&
		int64(c.MaxVideoPostDurationSec)*1000 >= q.Duration &&
		(!c.CommentDisabled || q.Info.DisableComment) &&
		(!c.DuetDisabled || q.Info.DisableDuet) &&
		(!c.StitchDisabled || q.Info.DisableStitch)
}

func (a *API) startDraft(w http.ResponseWriter, r *http.Request, v session) {
	if !v.CanUpload {
		fail(w, 403, uploadScopeRequired)
		return
	}
	// Decode only upload metadata. A draft never carries Direct Post settings.
	var q uploadRequest
	if !decode(w, r, &q) {
		return
	}
	if !q.valid() || q.Duration > (10*time.Minute).Milliseconds() {
		fail(w, 400, "invalid_request")
		return
	}
	a.initialize(w, v, q, uploadScopeRequired, func() (tiktok.Upload, error) {
		return a.provider.InitDraft(r.Context(), v.Access, q.Size)
	})
}

func (a *API) start(w http.ResponseWriter, r *http.Request, v session) {
	if !v.CanPublish {
		fail(w, 403, publishScopeRequired)
		return
	}
	// Omitted optional interaction flags must never turn an interaction on.
	q := startRequest{Info: tiktok.Post{DisableComment: true, DisableDuet: true, DisableStitch: true}}
	if !decode(w, r, &q) {
		return
	}
	if !q.valid() || (!a.audited && q.Info.PrivacyLevel != tiktok.SelfOnly) || !q.Info.ValidForUpload(q.Size) {
		fail(w, 400, "invalid_request")
		return
	}

	if _, err := a.store.attempt(v.account, q.Attempt); err == nil {
		fail(w, 409, "duplicate_attempt")
		return
	} else if !errors.Is(err, sql.ErrNoRows) {
		internal(w)
		return
	}

	creator, err := a.provider.CreatorInfo(r.Context(), v.Access)
	if err != nil {
		a.logUploadError(v, q.Attempt, "creator_error", err)
		upstream(w, postingError(err, publishScopeRequired))
		return
	}
	// TikTok also offers SELF_ONLY to public accounts. Unaudited clients
	// require a private account as well as a private post.
	if !a.audited && slices.Contains(creator.PrivacyLevelOptions, tiktok.PublicToEveryone) {
		fail(w, 403, "unaudited_client_can_only_post_to_private_accounts")
		return
	}
	if !q.allowed(creator) {
		fail(w, 409, "creator_settings_changed")
		return
	}

	a.initialize(w, v, q.uploadRequest, publishScopeRequired, func() (tiktok.Upload, error) {
		return a.provider.Init(r.Context(), v.Access, q.Info, q.Size)
	})
}

func (a *API) initialize(w http.ResponseWriter, v session, q uploadRequest, missingScope string, init func() (tiktok.Upload, error)) {
	reserved, err := a.store.reserve(v.account, q.Attempt, a.now())
	if err != nil {
		internal(w)
		return
	}
	if !reserved {
		fail(w, 409, "duplicate_attempt")
		return
	}

	chunkSize := tiktok.UploadChunkSize(q.Size)
	a.uploadLog(v, q.Attempt).Info("tiktok_upload", "event", "init", "video_size", q.Size,
		"chunk_size", chunkSize, "chunk_count", q.Size/chunkSize)
	upload, err := init()
	if err != nil {
		err = postingError(err, missingScope)
		a.logUploadError(v, q.Attempt, "init_error", err)
		// No bytes could be sent without a signed URL. Retain the ID so
		// resending this request cannot cause another initialization.
		if a.store.finish(v.account, q.Attempt, tiktok.Result{Status: "FAILED", FailReason: tiktok.ErrorCode(err)}) != nil {
			internal(w)
			return
		}
		upstream(w, err)
		return
	}
	if a.store.accepted(v.account, q.Attempt, upload.PublishID) != nil {
		internal(w)
		return
	}
	reply(w, 200, map[string]any{
		"upload_url": upload.UploadURL,
		"chunk_size": chunkSize,
	})
}

func (a *API) status(w http.ResponseWriter, r *http.Request, v session) {
	id := r.PathValue("attempt")
	if !attemptPattern.MatchString(id) {
		fail(w, 400, "invalid_request")
		return
	}
	post, err := a.store.attempt(v.account, id)
	if errors.Is(err, sql.ErrNoRows) {
		fail(w, 404, "not_found")
		return
	}
	if err != nil {
		internal(w)
		return
	}
	if post.outcome != "" {
		reply(w, 200, tiktok.Result{Status: post.outcome, FailReason: post.reason})
		return
	}
	if post.publishID == "" {
		// Init holds this account's lock until the ID has been committed.
		// An empty ID here means an interrupted init, never a handed-out URL.
		result := tiktok.Result{Status: "FAILED", FailReason: "initialization_interrupted"}
		a.logStatus(v, id, result)
		reply(w, 200, result)
		return
	}
	result, err := a.provider.Status(r.Context(), v.Access, post.publishID)
	if err != nil {
		a.logUploadError(v, id, "status_error", err)
		if tiktok.ErrorCode(err) == "invalid_publish_id" && a.now().Unix()-post.created >= int64(uploadLifetime.Seconds()) {
			result = tiktok.Result{Status: "FAILED", FailReason: "upload_expired"}
		} else {
			upstream(w, err)
			return
		}
	}
	a.logStatus(v, id, result)
	if result.Status == "PROCESSING_UPLOAD" && r.Header.Get("X-Pam-Status-Mode") != "bounded" {
		legacyUploadStatus(w, result, a.now().Sub(time.Unix(post.created, 0)))
		return
	}
	if result.Status == "PUBLISH_COMPLETE" || result.Status == "FAILED" {
		if a.store.finish(v.account, id, result) != nil {
			internal(w)
			return
		}
	}
	reply(w, 200, result)
}

// Versions 1.5.1 and 1.5.2 poll every PROCESSING_UPLOAD indefinitely.
// Never persist a compatibility response as TikTok's final outcome.
func legacyUploadStatus(w http.ResponseWriter, result tiktok.Result, age time.Duration) {
	empty := result.UploadedBytes != nil && *result.UploadedBytes == 0
	// Reservation precedes URL issuance. Allow for the 21-second init
	// request budget and clock rounding before releasing an empty upload.
	expired := age >= uploadLifetime+time.Minute
	switch {
	case expired && empty:
		reply(w, http.StatusOK, tiktok.Result{Status: "FAILED", FailReason: "upload_expired"})
	case expired || (empty && age >= 2*time.Minute):
		// 409 shows the existing warning and preserves the ID for a manual
		// check. Age alone cannot rule out a complete or delayed transfer.
		fail(w, http.StatusConflict, "status_expired")
	default:
		reply(w, http.StatusOK, result)
	}
}
