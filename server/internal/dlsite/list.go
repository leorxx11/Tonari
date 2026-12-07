package dlsite

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"strings"

	"github.com/PuerkitoBio/goquery"
)

const listPageSize = 30

// ListItem is a work as a list shows it.
type ListItem struct {
	ProductID     string   `json:"productId"`
	Title         string   `json:"title"`
	Circle        *string  `json:"circle"`
	VoiceActors   []string `json:"voiceActors"`
	CoverURL      string   `json:"coverUrl"`
	Price         *int     `json:"price"`
	OfficialPrice *int     `json:"officialPrice"`
	// DiscountRate is set only during a sale.
	DiscountRate *int `json:"discountRate"`
	Sales        *int `json:"sales"`
}

type ListPage struct {
	Items []ListItem `json:"items"`
	// Total counts the works of the whole list.
	Total int `json:"total"`
}

var (
	floors       = map[string]bool{"maniax": true, "home": true}
	rankingTerms = map[string]bool{"day": true, "week": true, "month": true}
	sorts        = map[string]string{
		"popular": "trend", "newest": "release_d", "oldest": "release", "sales": "dl_d",
		"cheapest": "price", "priciest": "price_d", "rating": "rate_d", "reviews": "review_d",
	}
)

func ValidFloor(floor string) bool { return floors[floor] }

func ValidRankingTerm(term string) bool { return rankingTerms[term] }

func ValidSort(sort string) bool {
	_, ok := sorts[sort]
	return ok
}

// Search narrows the list of voice works; the empty one is every work.
type Search struct {
	Keyword  string
	Creator  string
	Circle   string
	GenreID  string
	SeriesID string
	OnSale   bool
	Sort     string
}

// conditions are the account defaults the lists are read with: male-oriented
// doujin voice works in Japanese, Chinese (either script) or no language.
const conditions = "sex_category%5B0%5D/male/work_category%5B0%5D/doujin/work_type_category%5B0%5D/audio" +
	"/options_and_or/or/options%5B0%5D/JPN/options%5B1%5D/CHI/options%5B2%5D/CHI_HANS/options%5B3%5D/CHI_HANT/options%5B4%5D/NM"

// address writes spaces as "+": DLsite answers 403 to "%20" in a search path.
func (s Search) address(floor string, page int) string {
	path := conditions
	if s.OnSale {
		path += "/campaign/campaign"
	}
	if s.Keyword != "" {
		path += "/keyword/" + url.QueryEscape(s.Keyword)
	}
	if s.Creator != "" {
		// A creator matches exactly only in quotes, as in DLsite's own links.
		path += "/keyword_creater/" + url.QueryEscape(`"`+s.Creator+`"`)
	}
	if s.Circle != "" {
		path += "/keyword_maker_name/" + url.QueryEscape(s.Circle)
	}
	if s.GenreID != "" {
		path += "/genre%5B0%5D/" + url.QueryEscape(s.GenreID)
	}
	if s.SeriesID != "" {
		path += "/title_id/" + url.QueryEscape(s.SeriesID)
	}
	return fmt.Sprintf("https://www.dlsite.com/%s/fsr/ajax/=/%s/order/%s/per_page/%d/page/%d", floor, path, sorts[s.Sort], listPageSize, page)
}

// Search reads one page of 30 works, `page` counted from 1.
func (c *Client) Search(ctx context.Context, floor string, search Search, page int) (*ListPage, error) {
	body, err := c.get(ctx, search.address(floor, page))
	if err != nil {
		return nil, err
	}
	var result struct {
		SearchResult string `json:"search_result"`
		PageInfo     struct {
			Count int `json:"count"`
		} `json:"page_info"`
	}
	if err := json.Unmarshal(body, &result); err != nil {
		return nil, fmt.Errorf("search: %w", err)
	}
	doc, err := goquery.NewDocumentFromReader(strings.NewReader(result.SearchResult))
	if err != nil {
		return nil, err
	}
	var entries []ListItem
	doc.Find("li[data-list_item_product_id]").Each(func(_ int, item *goquery.Selection) {
		entries = append(entries, ListItem{
			ProductID:   item.AttrOr("data-list_item_product_id", ""),
			Circle:      text(item.Find("dd.maker_name > a").First()),
			VoiceActors: texts(item.Find(".author a")),
		})
	})
	items, err := c.fill(ctx, floor, entries)
	if err != nil {
		return nil, err
	}
	return &ListPage{Items: items, Total: result.PageInfo.Count}, nil
}

// Ranking is the top 100 voice works of the term, on one page.
func (c *Client) Ranking(ctx context.Context, floor, term string) (*ListPage, error) {
	body, err := c.get(ctx, "https://www.dlsite.com/"+floor+"/ranking/"+term+"?category=voice")
	if err != nil {
		return nil, err
	}
	doc, err := goquery.NewDocumentFromReader(bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	var entries []ListItem
	doc.Find("#ranking_table tr").Each(func(_ int, row *goquery.Selection) {
		id := strings.TrimPrefix(row.Find("input.__product_attributes").First().AttrOr("id", ""), "_")
		if id == "" {
			return
		}
		entries = append(entries, ListItem{
			ProductID:   id,
			Circle:      text(row.Find("dd.maker_name > a").First()),
			VoiceActors: texts(row.Find("dd.maker_name .author a")),
		})
	})
	if len(entries) == 0 {
		return nil, fmt.Errorf("ranking %s/%s: no works on the page", floor, term)
	}
	items, err := c.fill(ctx, floor, entries)
	if err != nil {
		return nil, err
	}
	return &ListPage{Items: items, Total: len(entries)}, nil
}

// fill adds titles, covers and prices from one product-info request, since
// list thumbnails are square crops and list titles are sometimes masked. It
// drops works withdrawn since DLsite cached the list.
func (c *Client) fill(ctx context.Context, floor string, entries []ListItem) ([]ListItem, error) {
	items := []ListItem{}
	if len(entries) == 0 {
		return items, nil
	}
	ids := make([]string, len(entries))
	for i, entry := range entries {
		ids[i] = entry.ProductID
	}
	infos, err := c.infos(ctx, floor, ids)
	if err != nil {
		return nil, err
	}
	for _, item := range entries {
		info, ok := infos[item.ProductID]
		if !ok {
			continue
		}
		item.Title = info.WorkName
		item.CoverURL = absolute(info.WorkImage)
		item.Price = info.Price.int()
		item.OfficialPrice = info.OfficialPrice.int()
		item.Sales = info.DLCount.int()
		if info.IsDiscount {
			item.DiscountRate = info.DiscountRate.int()
		}
		items = append(items, item)
	}
	return items, nil
}
