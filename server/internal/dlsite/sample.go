package dlsite

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"

	"github.com/PuerkitoBio/goquery"
)

// Sample is a work's preview on chobit: the audio tracks the circle put up,
// each a short m4a, and any preview videos. Both are empty without one.
type Sample struct {
	Tracks []SampleTrack `json:"tracks"`
	Videos []SampleVideo `json:"videos"`
}

type SampleTrack struct {
	Title string `json:"title"`
	URL   string `json:"url"`
	// Playtime is as chobit writes it, mm:ss.
	Playtime string `json:"playtime"`
}

type SampleVideo struct {
	Title  string  `json:"title"`
	URL    string  `json:"url"`
	Poster *string `json:"poster"`
}

// Sample reads a work's preview; a translation edition's is under the original.
func (c *Client) Sample(ctx context.Context, id string) (*Sample, error) {
	sample, err := c.chobit(ctx, id)
	if err != nil || len(sample.Tracks)+len(sample.Videos) > 0 {
		return sample, err
	}
	work, err := c.page(ctx, id)
	if err != nil {
		return nil, err
	}
	if work.OriginalProductID == nil {
		return sample, nil
	}
	return c.chobit(ctx, *work.OriginalProductID)
}

func (c *Client) chobit(ctx context.Context, id string) (*Sample, error) {
	body, err := c.get(ctx, "https://chobit.cc/api/v1/dlsite/embed?workno="+id)
	if err != nil {
		return nil, err
	}
	var embeds struct {
		Works []struct {
			EmbedURL string `json:"embed_url"`
			FileType string `json:"file_type"`
		} `json:"works"`
	}
	if err := json.Unmarshal(body, &embeds); err != nil {
		return nil, fmt.Errorf("chobit: %w", err)
	}
	sample := &Sample{Tracks: []SampleTrack{}, Videos: []SampleVideo{}}
	for _, embed := range embeds.Works {
		if embed.FileType != "audio" && embed.FileType != "video" {
			continue
		}
		page, err := c.get(ctx, embed.EmbedURL)
		if err != nil {
			return nil, err
		}
		doc, err := goquery.NewDocumentFromReader(bytes.NewReader(page))
		if err != nil {
			return nil, err
		}
		if embed.FileType == "audio" {
			sample.Tracks = append(sample.Tracks, sampleTracks(doc)...)
		} else {
			sample.Videos = append(sample.Videos, sampleVideos(doc)...)
		}
	}
	return sample, nil
}

func sampleTracks(doc *goquery.Document) []SampleTrack {
	var tracks []SampleTrack
	doc.Find(".track-list li[data-src]").Each(func(_ int, item *goquery.Selection) {
		tracks = append(tracks, SampleTrack{
			Title:    item.AttrOr("data-title", ""),
			URL:      item.AttrOr("data-src", ""),
			Playtime: item.AttrOr("data-playtime", ""),
		})
	})
	return tracks
}

// sampleVideos takes the rendition chobit plays by default (720p), else the first.
func sampleVideos(doc *goquery.Document) []SampleVideo {
	var videos []SampleVideo
	doc.Find(".player-box[data-title]").Each(func(_ int, box *goquery.Selection) {
		video := box.Find("video").First()
		source := video.Find("source[data-default]").First()
		if source.Length() == 0 {
			source = video.Find("source").First()
		}
		if url := attr(source, "src"); url != nil {
			videos = append(videos, SampleVideo{Title: box.AttrOr("data-title", ""), URL: *url, Poster: attr(video, "data-poster")})
		}
	})
	return videos
}
