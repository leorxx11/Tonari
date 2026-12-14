package fanza

import (
	"context"
	"encoding/json"
	"fmt"
	"time"
)

const (
	listPageSize = 20
	// FANZA ranks the first hundred works of each term.
	rankingDepth = 100
)

// ListItem is a work in one of FANZA's lists: a ranking, new releases, sales,
// a search or an actress's works.
type ListItem struct {
	CID string `json:"cid"`
	// Number is the product code (SSIS-001), a variant's too (START-023-V reads
	// START-023); null when the maker's code is not one.
	Number          *string    `json:"number"`
	Title           string     `json:"title"`
	FrontCoverURL   string     `json:"frontCoverUrl"`
	Actresses       []string   `json:"actresses"`
	ContentType     string     `json:"contentType"`
	ReleaseStatus   *string    `json:"releaseStatus"`
	Exclusive       bool       `json:"exclusive"`
	DeliveryStartAt time.Time  `json:"deliveryStartAt"`
	Rating          ListRating `json:"rating"`
	Price           *Price     `json:"price"`
	Rank            *int       `json:"rank"`
}

type ListRating struct {
	Average float64 `json:"average"`
	Total   int     `json:"total"`
}

// Price is the lowest one across qualities, tax included; Effective is below
// Regular while a sale runs, until SaleEndsAt.
type Price struct {
	Regular    int        `json:"regular"`
	Effective  int        `json:"effective"`
	SaleEndsAt *time.Time `json:"saleEndsAt"`
}

type ListPage struct {
	Items   []ListItem `json:"items"`
	HasMore bool       `json:"hasMore"`
	// Total counts every work of a search or an actress, null for rankings and front-page lists.
	Total *int `json:"total"`
}

var (
	rankingTerms = map[string]bool{"daily": true, "weekly": true, "monthly": true}
	searchSorts  = map[string]string{"popular": "SALES_RANK_SCORE", "newest": "DELIVERY_START_DATE", "rating": "REVIEW_RANK_SCORE", "cheapest": "LOWEST_PRICE"}
)

func ValidRankingTerm(term string) bool { return rankingTerms[term] }

func ValidSearchSort(sort string) bool {
	_, ok := searchSorts[sort]
	return ok
}

// Ranking is FANZA's daily, weekly or monthly sales ranking of the AV floor.
func (c *Client) Ranking(ctx context.Context, term string, page int) (*ListPage, error) {
	offset := (page - 1) * listPageSize
	if offset >= rankingDepth {
		return &ListPage{Items: []ListItem{}}, nil
	}
	var data struct {
		PPVContentRanking struct {
			Items []struct {
				ID   string
				Rank int
			}
		}
	}
	variables := map[string]any{"limit": listPageSize, "offset": offset, "filter": map[string]any{term: map[string]any{"floor": "AV"}}}
	if err := c.query(ctx, rankingQuery, variables, &data); err != nil {
		return nil, err
	}
	ids := make([]string, len(data.PPVContentRanking.Items))
	ranks := make(map[string]int, len(ids))
	for i, item := range data.PPVContentRanking.Items {
		ids[i] = item.ID
		ranks[item.ID] = item.Rank
	}
	items, err := c.listItems(ctx, ids)
	if err != nil {
		return nil, err
	}
	for i := range items {
		rank := ranks[items[i].CID]
		items[i].Rank = &rank
	}
	return &ListPage{Items: items, HasMore: len(ids) == listPageSize && offset+listPageSize < rankingDepth}, nil
}

// NewReleases lists what was delivered last, newest first, leaving out pre-orders.
func (c *Client) NewReleases(ctx context.Context, page int) (*ListPage, error) {
	return c.search(ctx, searchInput{sort: "DELIVERY_START_DATE", excludeUndelivered: true}, page, false)
}

// Sales lists the works on sale, best selling first.
func (c *Client) Sales(ctx context.Context, page int) (*ListPage, error) {
	return c.search(ctx, searchInput{sort: "SALES_RANK_SCORE", filter: map[string]any{"isSaleItemsOnly": true}}, page, false)
}

// Search finds works by keyword or product code in the given order: popular,
// newest, rating or cheapest.
func (c *Client) Search(ctx context.Context, word, sort string, page int) (*ListPage, error) {
	if number, ok := ParseNumber(word); ok {
		word = number.searchWord()
	}
	return c.search(ctx, searchInput{sort: searchSorts[sort], word: word}, page, true)
}

// ActressWorks lists an actress's works, latest delivery first, pre-orders included.
func (c *Client) ActressWorks(ctx context.Context, actressID string, page int) (*ListPage, error) {
	filter := map[string]any{"actressIds": map[string]any{"ids": []map[string]any{{"id": actressID}}}}
	return c.search(ctx, searchInput{sort: "DELIVERY_START_DATE", filter: filter}, page, true)
}

type searchInput struct {
	sort               string
	word               string
	filter             map[string]any
	excludeUndelivered bool
}

func (c *Client) search(ctx context.Context, in searchInput, page int, withTotal bool) (*ListPage, error) {
	variables := map[string]any{
		"limit": listPageSize, "offset": (page - 1) * listPageSize, "sort": in.sort,
		"filter": in.filter, "excludeUndelivered": in.excludeUndelivered,
	}
	if in.word != "" {
		variables["queryWord"] = in.word
	}
	var data struct {
		LegacySearchPPV struct {
			Result struct {
				Contents []struct{ ID string }
				PageInfo struct {
					HasNext    bool
					TotalCount int
				}
			}
		}
	}
	if err := c.query(ctx, listQuery, variables, &data); err != nil {
		return nil, err
	}
	result := data.LegacySearchPPV.Result
	ids := make([]string, len(result.Contents))
	for i, content := range result.Contents {
		ids[i] = content.ID
	}
	items, err := c.listItems(ctx, ids)
	if err != nil {
		return nil, err
	}
	list := &ListPage{Items: items, HasMore: result.PageInfo.HasNext}
	if withTotal {
		list.Total = &result.PageInfo.TotalCount
	}
	return list, nil
}

type listData struct {
	ID                  string
	MakerContentID      string
	Title               string
	ContentType         string
	ReleaseStatus       *string
	IsExclusiveDelivery bool
	DeliveryStartDate   time.Time
	PackageImage        struct{ MediumURL string }
	Actresses           []struct{ Name string }
	Pricing             *struct {
		LowestEffectivePriceInclusiveTax int
		LowestRegularPriceInclusiveTax   int
		Sale                             *struct{ EndAt time.Time }
	}
}

// listItems fills in the works the lists name only by id, in their order;
// lists carry no product code, which marks works already in the library.
func (c *Client) listItems(ctx context.Context, ids []string) ([]ListItem, error) {
	items := []ListItem{}
	if len(ids) == 0 {
		return items, nil
	}
	query, variables := listItemsQuery(ids)
	var batch map[string]json.RawMessage
	if err := c.query(ctx, query, variables, &batch); err != nil {
		return nil, err
	}
	for i := range ids {
		var d *listData
		var review *ListRating
		if err := json.Unmarshal(batch[fmt.Sprintf("c%d", i)], &d); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(batch[fmt.Sprintf("r%d", i)], &review); err != nil {
			return nil, err
		}
		if d == nil {
			continue
		}
		item := ListItem{
			CID:             d.ID,
			Title:           d.Title,
			FrontCoverURL:   d.PackageImage.MediumURL,
			Actresses:       make([]string, len(d.Actresses)),
			ContentType:     contentTypes[d.ContentType],
			Exclusive:       d.IsExclusiveDelivery,
			DeliveryStartAt: d.DeliveryStartDate.UTC(),
		}
		if n, _, ok := parseMakerCode(d.MakerContentID); ok {
			number := n.String()
			item.Number = &number
		}
		if d.ReleaseStatus != nil {
			if status, ok := releaseStatuses[*d.ReleaseStatus]; ok {
				item.ReleaseStatus = &status
			}
		}
		for j, a := range d.Actresses {
			item.Actresses[j] = a.Name
		}
		if review != nil {
			item.Rating = *review
		}
		if p := d.Pricing; p != nil {
			item.Price = &Price{Regular: p.LowestRegularPriceInclusiveTax, Effective: p.LowestEffectivePriceInclusiveTax}
			if p.Sale != nil {
				end := p.Sale.EndAt.UTC()
				item.Price.SaleEndsAt = &end
			}
		}
		items = append(items, item)
	}
	return items, nil
}
