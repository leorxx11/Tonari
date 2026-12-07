package dlsite

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"

	"github.com/PuerkitoBio/goquery"
)

// Work is what a work's page says, apart from the numbers in Stats.
type Work struct {
	ProductID   string  `json:"productId"`
	Title       string  `json:"title"`
	TitleRomaji *string `json:"titleRomaji"`
	// OriginalProductID is set on a translation edition.
	OriginalProductID *string `json:"originalProductId"`
	CircleID          *string `json:"circleId"`
	CircleName        *string `json:"circleName"`
	// ReleaseDate is a Japanese calendar date, 2026-02-09.
	ReleaseDate          *string  `json:"releaseDate"`
	VoiceActors          []string `json:"voiceActors"`
	Illustrators         []string `json:"illustrators"`
	ScenarioWriters      []string `json:"scenarioWriters"`
	Musicians            []string `json:"musicians"`
	AgeRating            *string  `json:"ageRating"`
	WorkType             *string  `json:"workType"`
	WorkTypeName         *string  `json:"workTypeName"`
	FileFormats          []string `json:"fileFormats"`
	SupportedLanguages   []string `json:"supportedLanguages"`
	Genres               []Genre  `json:"genres"`
	FileSize             *string  `json:"fileSize"`
	SeriesID             *string  `json:"seriesId"`
	SeriesName           *string  `json:"seriesName"`
	DescriptionHTML      *string  `json:"descriptionHtml"`
	MainImageURL         string   `json:"mainImageUrl"`
	SampleImageURLs      []string `json:"sampleImageUrls"`
	DescriptionImageURLs []string `json:"descriptionImageUrls"`
}

type Genre struct {
	ID   *string `json:"id"`
	Name string  `json:"name"`
}

// Work reads a work's page. A translation edition has its own page, but a
// sparse one (no sample images, often no cast), so the original's fills it in.
func (c *Client) Work(ctx context.Context, id string) (*Work, error) {
	work, err := c.page(ctx, id)
	if err != nil || work.OriginalProductID == nil {
		return work, err
	}
	original, err := c.page(ctx, *work.OriginalProductID)
	if errors.Is(err, ErrNotFound) {
		return work, nil
	}
	if err != nil {
		return nil, err
	}
	return merge(work, original), nil
}

func (c *Client) page(ctx context.Context, id string) (*Work, error) {
	body, err := c.get(ctx, "https://www.dlsite.com/maniax/work/=/product_id/"+id+".html")
	if err != nil {
		return nil, err
	}
	return parseWork(body, id)
}

var (
	// imageID finds the original's number in a translation's main image, which is always the original's:
	// //img.dlsite.jp/modpub/images2/work/doujin/RJ01479000/RJ01478826_img_main.jpg
	imageID     = regexp.MustCompile(`/work/[^/]+/[A-Za-z]+\d+/([A-Za-z]+\d+)_img_`)
	releaseDate = regexp.MustCompile(`(\d{4})年(\d{1,2})月(\d{1,2})日`)
	genreID     = regexp.MustCompile(`/genre/(\d+)`)
	seriesID    = regexp.MustCompile(`/title_id/(\w+)`)
)

// parseWork needs the title and main image; every other field is read on its
// own, so one that moved on the page doesn't lose the rest.
func parseWork(page []byte, id string) (*Work, error) {
	doc, err := goquery.NewDocumentFromReader(bytes.NewReader(page))
	if err != nil {
		return nil, err
	}
	title := text(doc.Find("#work_name").First())
	mainImage, _ := doc.Find(`meta[property="og:image"]`).First().Attr("content")
	if title == nil || mainImage == "" {
		return nil, fmt.Errorf("%s: no title or main image on the work page", id)
	}

	outline := map[string]*goquery.Selection{}
	doc.Find(".c-productInfo__item").Each(func(_ int, item *goquery.Selection) {
		if key := text(item.Find("dt.c-productInfo__key").First()); key != nil {
			outline[*key] = item.Find("dd.c-productInfo__value").First()
		}
	})
	value := func(key string) *goquery.Selection {
		if v, ok := outline[key]; ok {
			return v
		}
		return &goquery.Selection{}
	}

	maker := doc.Find(".ga4_event_item_" + id).First()
	if maker.Length() == 0 {
		maker = doc.Find("[data-product_id][data-maker_id]").First()
	}
	series := value("系列名").Find("a").First()
	description := doc.Find(".c-productInfo__inner:has(section.c-productContent)").First()

	work := &Work{
		ProductID:          id,
		Title:              *title,
		TitleRomaji:        romaji(doc),
		CircleID:           attr(maker, "data-maker_id"),
		CircleName:         text(doc.Find(".c-productInfo__makerName").First()),
		VoiceActors:        texts(value("声优").Find("a")),
		Illustrators:       texts(value("插画").Find("a")),
		ScenarioWriters:    texts(value("剧情").Find("a")),
		Musicians:          texts(value("音乐").Find("a")),
		AgeRating:          text(value("年龄指定")),
		WorkType:           attr(doc.Find("[data-product_id][data-work_type]").First(), "data-work_type"),
		WorkTypeName:       text(value("作品形式")),
		FileFormats:        fileFormats(value("文件形式")),
		SupportedLanguages: texts(value("支持的语言").Find("a")),
		Genres:             []Genre{},
		FileSize:           text(value("文件容量")),
		SeriesID:           match(seriesID, series.AttrOr("href", "")),
		SeriesName:         text(series),
		MainImageURL:       absolute(mainImage),
		SampleImageURLs:    []string{},
	}
	if original := match(imageID, mainImage); original != nil && *original != id {
		work.OriginalProductID = original
	}
	if m := releaseDate.FindStringSubmatch(value("发售日").Text()); m != nil {
		date := fmt.Sprintf("%s-%02s-%02s", m[1], m[2], m[3])
		work.ReleaseDate = &date
	}
	value("分类").Find("a").Each(func(_ int, a *goquery.Selection) {
		if name := text(a); name != nil {
			work.Genres = append(work.Genres, Genre{ID: match(genreID, a.AttrOr("href", "")), Name: *name})
		}
	})
	if html, err := description.Html(); err == nil && strings.TrimSpace(html) != "" {
		html = strings.TrimSpace(html)
		work.DescriptionHTML = &html
	}
	for _, src := range images(doc.Find(".key-visual-slider img")) {
		if !strings.Contains(src, "_img_main") {
			work.SampleImageURLs = append(work.SampleImageURLs, src)
		}
	}
	work.DescriptionImageURLs = images(description.Find("img"))
	return work, nil
}

// merge keeps the translation's own text (title, description, languages) and
// takes what its page leaves out (gallery, cast, size, tags) from the original.
func merge(t, o *Work) *Work {
	m := *t
	m.TitleRomaji = first(t.TitleRomaji, o.TitleRomaji)
	m.CircleID = first(t.CircleID, o.CircleID)
	m.CircleName = first(t.CircleName, o.CircleName)
	m.ReleaseDate = first(o.ReleaseDate, t.ReleaseDate)
	m.VoiceActors = filled(o.VoiceActors, t.VoiceActors)
	m.Illustrators = filled(o.Illustrators, t.Illustrators)
	m.ScenarioWriters = filled(o.ScenarioWriters, t.ScenarioWriters)
	m.Musicians = filled(o.Musicians, t.Musicians)
	m.AgeRating = first(t.AgeRating, o.AgeRating)
	m.WorkType = first(t.WorkType, o.WorkType)
	m.WorkTypeName = first(t.WorkTypeName, o.WorkTypeName)
	m.FileFormats = filled(t.FileFormats, o.FileFormats)
	m.SupportedLanguages = filled(t.SupportedLanguages, o.SupportedLanguages)
	m.Genres = filled(o.Genres, t.Genres)
	m.FileSize = first(o.FileSize, t.FileSize)
	m.SeriesID = first(t.SeriesID, o.SeriesID)
	m.SeriesName = first(t.SeriesName, o.SeriesName)
	m.DescriptionHTML = first(t.DescriptionHTML, o.DescriptionHTML)
	m.MainImageURL = o.MainImageURL
	m.SampleImageURLs = filled(o.SampleImageURLs, t.SampleImageURLs)
	m.DescriptionImageURLs = filled(t.DescriptionImageURLs, o.DescriptionImageURLs)
	return &m
}

func first(a, b *string) *string {
	if a != nil {
		return a
	}
	return b
}

func filled[T any](a, b []T) []T {
	if len(a) > 0 {
		return a
	}
	return b
}

// romaji is the title in the page's schema.org Product block, the only place
// DLsite writes it.
func romaji(doc *goquery.Document) *string {
	var name *string
	doc.Find(`script[type="application/ld+json"]`).EachWithBreak(func(_ int, s *goquery.Selection) bool {
		var product struct {
			Type          string  `json:"@type"`
			AlternateName *string `json:"alternateName"`
		}
		if json.Unmarshal([]byte(s.Text()), &product) != nil || product.Type != "Product" {
			return true
		}
		name = product.AlternateName
		return false
	})
	return name
}

// fileFormats reads `<span>WAV</span> / MP3同梱`: labelled formats, then the
// extras written after slashes.
func fileFormats(value *goquery.Selection) []string {
	box := value.Find("div").First()
	formats := texts(box.Find("span"))
	own := box.Contents().FilterFunction(func(_ int, s *goquery.Selection) bool { return goquery.NodeName(s) == "#text" }).Text()
	for _, part := range strings.Split(own, "/") {
		if part = strings.TrimSpace(part); part != "" {
			formats = append(formats, part)
		}
	}
	return formats
}

// images lists each image's address, lazy-loaded ones included.
func images(imgs *goquery.Selection) []string {
	urls := []string{}
	imgs.Each(func(_ int, img *goquery.Selection) {
		src := img.AttrOr("src", "")
		if src == "" {
			src = img.AttrOr("data-src", "")
		}
		if src != "" {
			urls = append(urls, absolute(src))
		}
	})
	return urls
}

// Full-width spaces are part of DLsite's titles and stay.
var spaces = regexp.MustCompile(`[ \t\n\f\r\x{a0}]+`)

// text is an element's text as a browser shows it on one line, nil when empty.
func text(s *goquery.Selection) *string {
	t := strings.TrimSpace(spaces.ReplaceAllString(s.Text(), " "))
	if t == "" {
		return nil
	}
	return &t
}

func texts(s *goquery.Selection) []string {
	out := []string{}
	s.Each(func(_ int, item *goquery.Selection) {
		if t := text(item); t != nil {
			out = append(out, *t)
		}
	})
	return out
}

func attr(s *goquery.Selection, name string) *string {
	if v := s.AttrOr(name, ""); v != "" {
		return &v
	}
	return nil
}

func match(re *regexp.Regexp, s string) *string {
	if m := re.FindStringSubmatch(s); m != nil {
		return &m[1]
	}
	return nil
}

func absolute(url string) string {
	if strings.HasPrefix(url, "//") {
		return "https:" + url
	}
	return url
}
