package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"

	"github.com/pion/webrtc/v4"
)

const (
	maxBytes    = 48 << 20
	chunkBytes  = 16 << 10
	windowBytes = 1 << 20
)

type control struct {
	Type      string `json:"type"`
	Version   int    `json:"version,omitempty"`
	Bytes     int    `json:"bytes,omitempty"`
	MIME      string `json:"mime,omitempty"`
	ChunkSize int    `json:"chunkSize,omitempty"`
	FileName  string `json:"fileName,omitempty"`
	SHA256    string `json:"sha256,omitempty"`
}

type result struct {
	Bytes  int        `json:"bytes"`
	Chunks int        `json:"chunks"`
	SHA256 string     `json:"sha256"`
	ICE    *iceReport `json:"ice,omitempty"`
	DCEP   string     `json:"dcep,omitempty"`
}

func readMessage(ctx context.Context, to *peer) (webrtc.DataChannelMessage, error) {
	select {
	case <-ctx.Done():
		return webrtc.DataChannelMessage{}, context.Cause(ctx)
	case msg := <-to.incoming:
		return msg, nil
	}
}

func exchange(ctx context.Context, from, to *peer, want control, trace *fixtures) error {
	data, err := json.Marshal(want)
	if err != nil {
		return err
	}
	if err := from.dc.SendText(string(data)); err != nil {
		return err
	}
	msg, err := readMessage(ctx, to)
	if err != nil {
		return fmt.Errorf("wait for %s: %w", want.Type, err)
	}
	var got control
	if !msg.IsString || len(msg.Data) > 1024 || json.Unmarshal(msg.Data, &got) != nil || got != want {
		return fmt.Errorf("invalid %s message", want.Type)
	}
	if trace != nil {
		trace.frames = append(trace.frames, frame{From: from.role, Text: string(msg.Data)})
	}
	return nil
}

// Drive both ends of the loopback session. The sender waits for a progress
// report after each window, bounding outstanding data even with a slow reader.
func transfer(ctx context.Context, sender, receiver *peer, src io.Reader, size, chunk int, trace *fixtures) (result, error) {
	// Keep the loopback trace deterministic and independent of local paths.
	begin := control{
		Type: "begin", Version: 1, Bytes: size, MIME: "video/mp4", ChunkSize: chunk,
		FileName: "Café #3 100% - 1250-6800 (2).mp4",
	}
	if err := exchange(ctx, sender, receiver, begin, trace); err != nil {
		return result{}, err
	}
	if err := exchange(ctx, receiver, sender, control{Type: "ready"}, trace); err != nil {
		return result{}, err
	}

	sent, received := sha256.New(), sha256.New()
	buf := make([]byte, chunk)
	var sentBytes, receivedBytes, chunks int
	for sentBytes < size {
		for range cap(receiver.incoming) {
			if sentBytes == size {
				break
			}
			if err := context.Cause(ctx); err != nil {
				return result{}, err
			}
			part := buf[:min(chunk, size-sentBytes)]
			if _, err := io.ReadFull(src, part); err != nil {
				return result{}, fmt.Errorf("read payload: %w", err)
			}
			sent.Write(part)
			if err := sender.dc.Send(part); err != nil {
				return result{}, fmt.Errorf("send binary: %w", err)
			}
			sentBytes += len(part)
		}
		for receivedBytes < sentBytes {
			msg, err := readMessage(ctx, receiver)
			if err != nil {
				return result{}, fmt.Errorf("receive binary: %w", err)
			}
			if msg.IsString || len(msg.Data) != min(chunk, size-receivedBytes) {
				return result{}, errors.New("unexpected binary message type or size")
			}
			received.Write(msg.Data)
			receivedBytes += len(msg.Data)
			chunks++
			if trace != nil {
				trace.frames = append(trace.frames, frame{From: sender.role, Binary: msg.Data})
			}
		}
		if err := exchange(ctx, receiver, sender, control{Type: "progress", Bytes: receivedBytes}, trace); err != nil {
			return result{}, err
		}
	}
	end := control{Type: "end", Bytes: sentBytes, SHA256: hex.EncodeToString(sent.Sum(nil))}
	if err := exchange(ctx, sender, receiver, end, trace); err != nil {
		return result{}, err
	}
	digest := hex.EncodeToString(received.Sum(nil))
	if digest != end.SHA256 || receivedBytes != size {
		return result{}, errors.New("receiver integrity check failed")
	}
	receipt := control{Type: "received", Bytes: receivedBytes, SHA256: digest}
	if err := exchange(ctx, receiver, sender, receipt, trace); err != nil {
		return result{}, err
	}
	return result{Bytes: receivedBytes, Chunks: chunks, SHA256: digest}, nil
}
