package service

import (
	"database/sql"
	"encoding/hex"
	"errors"
	"log/slog"
	"net/http"

	"pampunk.studio/tiktok/internal/tiktok"
)

const progressPattern = "POST /v1/posts/{attempt}/progress"

type progressReport struct {
	Event          string `json:"event"`
	ConfirmedBytes *int64 `json:"confirmed_bytes"`
	Retries        *int64 `json:"retries"`
	HTTPStatus     *int   `json:"http_status"`
	TransportError string `json:"transport_error"`
}

func (q progressReport) valid() bool {
	switch q.Event {
	case "progress", "retry", "completed", "interrupted":
	default:
		return false
	}
	switch q.TransportError {
	case "", "network_error", "upload_timeout", "upload_expired", "file_changed":
	default:
		return false
	}
	// Three retries per chunk on the largest supported file.
	maxRetries := 3 * (tiktok.MaxVideoSize / tiktok.UploadChunkSize(tiktok.MaxVideoSize))
	return q.Retries != nil && *q.Retries >= 0 && *q.Retries <= maxRetries &&
		(q.ConfirmedBytes == nil || (*q.ConfirmedBytes >= 0 && *q.ConfirmedBytes <= tiktok.MaxVideoSize)) &&
		(q.HTTPStatus == nil || (*q.HTTPStatus >= 100 && *q.HTTPStatus <= 599))
}

// Correlate events within one upload without logging any raw identifiers.
// The timestamp on each progress event is the server's observation time.
func (a *API) uploadLog(v session, id string) *slog.Logger {
	sum := mac(a.store.accountKey, "upload:"+v.account+":"+id)
	return a.logger.With("attempt", hex.EncodeToString(sum[:12]), "observed_at", a.now().UTC())
}

func (a *API) logUploadError(v session, id, event string, err error) {
	log := a.uploadLog(v, id)
	var upstream *tiktok.Error
	if errors.As(err, &upstream) && upstream.HTTPStatus != 0 {
		log = log.With("http_status", upstream.HTTPStatus)
	}
	log.Warn("tiktok_upload", "event", event, "error", tiktok.ErrorCode(err))
}

func (a *API) logStatus(v session, id string, result tiktok.Result) {
	log := a.uploadLog(v, id)
	if result.UploadedBytes != nil {
		log = log.With("uploaded_bytes", *result.UploadedBytes)
	}
	if result.FailReason != "" {
		log = log.With("fail_reason", result.FailReason)
	}
	log.Info("tiktok_upload", "event", "status", "status", result.Status)
}

// Reports are advisory. Only TikTok can establish the publication outcome.
func (a *API) progress(w http.ResponseWriter, r *http.Request, v session) {
	var q progressReport
	if !decode(w, r, &q) {
		return
	}
	id := r.PathValue("attempt")
	if !attemptPattern.MatchString(id) || !q.valid() {
		fail(w, 400, "invalid_request")
		return
	}
	post, err := a.store.attempt(v.account, id)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && post.publishID == "") {
		fail(w, 404, "not_found")
		return
	}
	if err != nil {
		internal(w)
		return
	}
	log := a.uploadLog(v, id)
	if q.ConfirmedBytes != nil {
		log = log.With("confirmed_bytes", *q.ConfirmedBytes)
	}
	if q.HTTPStatus != nil {
		log = log.With("http_status", *q.HTTPStatus)
	}
	if q.TransportError != "" {
		log = log.With("transport_error", q.TransportError)
	}
	log.Info("tiktok_upload", "event", q.Event, "retries", *q.Retries)
	reply(w, 200, fields{"status": "ok"})
}
