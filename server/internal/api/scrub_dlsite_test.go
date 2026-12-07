package api

import (
	"bytes"
	"encoding/json"
	"fmt"
	"maps"
	"regexp"
	"slices"
	"strings"

	"github.com/PuerkitoBio/goquery"
	"golang.org/x/net/html"
)

// What the parsers read, kept with its ancestors; the rest of a page goes.
var (
	keptFirst = []string{
		`meta[property="og:image"]`, "#work_name", ".c-productInfo__makerName",
		"[data-product_id][data-maker_id]", "[data-product_id][data-work_type]",
		".c-productInfo__inner:has(section.c-productContent)",
	}
	keptAll = []string{
		`script[type="application/ld+json"]`, ".key-visual-slider img", ".c-productInfo__item",
		"#ranking_table input.__product_attributes", "#ranking_table dd.maker_name",
		"li[data-list_item_product_id] dd.maker_name",
		".track-list li[data-src]", ".player-box[data-title] video",
	}
	keptAttributes = []string{
		"id", "class", "type", "property", "content", "src", "data-src", "data-product_id", "data-maker_id",
		"data-work_type", "data-list_item_product_id", "data-playtime", "data-default", "data-poster",
	}
	keptLinks = regexp.MustCompile(`/(genre|title_id)/\w+`)
	// Outline rows whose values are DLsite's own vocabulary rather than someone's words or name.
	keptRows = []string{"发售日", "年龄指定", "作品形式", "文件形式", "支持的语言", "分类", "文件容量"}
	keptInfo = []string{
		"work_image", "dl_count", "dl_count_total", "wishlist_count", "rate_average", "rate_average_2dp",
		"rate_count", "review_count", "price", "official_price", "discount_rate", "is_discount", "rank",
	}
)

// Lists are cut to this many works.
const recordedWorks = 3

func scrubDLsite(data []byte) ([]byte, error) {
	var object map[string]any
	if json.Unmarshal(data, &object) != nil {
		if json.Valid(data) {
			return data, nil
		}
		return scrubPage(data)
	}
	if result, ok := object["search_result"].(string); ok {
		page, err := scrubPage([]byte(result))
		if err != nil {
			return nil, err
		}
		object = map[string]any{"search_result": string(page), "page_info": object["page_info"]}
	}
	if embeds, ok := object["works"].([]any); ok {
		for i, embed := range embeds {
			work := embed.(map[string]any)
			embeds[i] = map[string]any{"embed_url": work["embed_url"], "file_type": work["file_type"]}
		}
	}
	works := 0
	for _, id := range slices.Sorted(maps.Keys(object)) {
		if info, ok := object[id].(map[string]any); ok && info["work_name"] != nil {
			works++
			kept := map[string]any{"work_name": fmt.Sprintf("work %d", works)}
			for _, key := range keptInfo {
				kept[key] = info[key]
			}
			object[id] = kept
		}
	}
	out, err := json.MarshalIndent(object, "", "  ")
	return append(out, '\n'), err
}

func scrubPage(data []byte) ([]byte, error) {
	doc, err := goquery.NewDocumentFromReader(bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	works := doc.Find("#ranking_table tr:has(input.__product_attributes), li[data-list_item_product_id]")
	works.Slice(min(recordedWorks, works.Length()), goquery.ToEnd).Remove()

	kept, ancestors := map[*html.Node]bool{}, map[*html.Node]bool{}
	keep := func(s *goquery.Selection) {
		for _, node := range s.Nodes {
			kept[node] = true
			for p := node.Parent; p != nil; p = p.Parent {
				ancestors[p] = true
			}
		}
	}
	for _, selector := range keptFirst {
		keep(doc.Find(selector).First())
	}
	for _, selector := range keptAll {
		keep(doc.Find(selector))
	}
	s := &pageScrubber{kept: kept, ancestors: ancestors}
	s.prune(doc.Nodes[0])
	page, err := doc.Html()
	return []byte(page + "\n"), err
}

type pageScrubber struct {
	kept, ancestors map[*html.Node]bool
	texts           int
}

func (s *pageScrubber) placeholder() string {
	s.texts++
	return fmt.Sprintf("text %d", s.texts)
}

func (s *pageScrubber) prune(node *html.Node) {
	s.attributes(node)
	for child := node.FirstChild; child != nil; {
		next := child.NextSibling
		switch {
		case s.kept[child]:
			s.scrub(child)
		case s.ancestors[child]:
			s.prune(child)
		default:
			node.RemoveChild(child)
		}
		child = next
	}
}

func (s *pageScrubber) scrub(node *html.Node) {
	s.attributes(node)
	if node.Type == html.TextNode && strings.TrimSpace(node.Data) != "" {
		node.Data = s.placeholder()
	}
	selection := goquery.NewDocumentFromNode(node).Selection
	if node.Data == "script" {
		var product struct {
			Type string `json:"@type"`
		}
		json.Unmarshal([]byte(selection.Text()), &product)
		node.FirstChild.Data = fmt.Sprintf(`{"@type":%q,"alternateName":"romaji"}`, product.Type)
		return
	}
	if selection.Is(".c-productInfo__item") && slices.Contains(keptRows, strings.TrimSpace(selection.Find("dt").First().Text())) {
		selection.Find("*").Each(func(_ int, child *goquery.Selection) { s.attributes(child.Nodes[0]) })
		return
	}
	for child := node.FirstChild; child != nil; child = child.NextSibling {
		if child.Data != "dt" {
			s.scrub(child)
		}
	}
}

func (s *pageScrubber) attributes(node *html.Node) {
	var attributes []html.Attribute
	for _, a := range node.Attr {
		switch {
		case a.Key == "href":
			if link := keptLinks.FindString(a.Val); link != "" {
				attributes = append(attributes, html.Attribute{Key: "href", Val: link})
			}
		case a.Key == "data-title":
			attributes = append(attributes, html.Attribute{Key: a.Key, Val: s.placeholder()})
		case slices.Contains(keptAttributes, a.Key):
			attributes = append(attributes, a)
		}
	}
	node.Attr = attributes
}
