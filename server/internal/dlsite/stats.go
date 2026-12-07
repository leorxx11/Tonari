package dlsite

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"math"
	"strconv"
	"strings"
)

// StatsBatchLimit is how many works one stats request may ask for.
const StatsBatchLimit = 30

// Stats are a work's fast-changing numbers.
type Stats struct {
	ProductID     string   `json:"productId"`
	DLCount       *int     `json:"dlCount"`
	WishlistCount *int     `json:"wishlistCount"`
	RateAverage   *float64 `json:"rateAverage"`
	RateCount     *int     `json:"rateCount"`
	ReviewCount   *int     `json:"reviewCount"`
	Price         *int     `json:"price"`
	OfficialPrice *int     `json:"officialPrice"`
	DiscountRate  *int     `json:"discountRate"`
	RankDay       *int     `json:"rankDay"`
	RankWeek      *int     `json:"rankWeek"`
	RankMonth     *int     `json:"rankMonth"`
}

// info is one work in the `product/info/ajax` response.
type info struct {
	WorkName       string `json:"work_name"`
	WorkImage      string `json:"work_image"`
	DLCount        number `json:"dl_count"`
	DLCountTotal   number `json:"dl_count_total"`
	WishlistCount  number `json:"wishlist_count"`
	RateAverage    number `json:"rate_average"`
	RateAverage2DP number `json:"rate_average_2dp"`
	RateCount      number `json:"rate_count"`
	ReviewCount    number `json:"review_count"`
	Price          number `json:"price"`
	OfficialPrice  number `json:"official_price"`
	DiscountRate   number `json:"discount_rate"`
	IsDiscount     bool   `json:"is_discount"`
	Rank           []struct {
		Term     string `json:"term"`
		Category string `json:"category"`
		Rank     number `json:"rank"`
	} `json:"rank"`
}

// number is a figure DLsite writes as a number or a string, and as null or
// false when there is none.
type number struct{ value *float64 }

func (n *number) UnmarshalJSON(data []byte) error {
	if v, err := strconv.ParseFloat(strings.Trim(string(data), `"`), 64); err == nil {
		n.value = &v
	}
	return nil
}

func (n number) int() *int {
	if n.value == nil {
		return nil
	}
	v := int(*n.value)
	return &v
}

// infos reads up to a hundred works at once; works DLsite doesn't know are left out.
func (c *Client) infos(ctx context.Context, floor string, ids []string) (map[string]info, error) {
	body, err := c.get(ctx, "https://www.dlsite.com/"+floor+"/product/info/ajax?product_id="+strings.Join(ids, ","))
	if err != nil {
		return nil, err
	}
	// PHP writes an empty map as an array.
	if bytes.Equal(bytes.TrimSpace(body), []byte("[]")) {
		return nil, nil
	}
	var infos map[string]info
	if err := json.Unmarshal(body, &infos); err != nil {
		return nil, fmt.Errorf("product info: %w", err)
	}
	return infos, nil
}

// BatchStats reads up to StatsBatchLimit works, in the order asked, leaving
// out those DLsite has no numbers for.
func (c *Client) BatchStats(ctx context.Context, ids []string) ([]Stats, error) {
	infos, err := c.infos(ctx, "maniax", ids)
	if err != nil {
		return nil, err
	}
	items := []Stats{}
	for _, id := range ids {
		stats := infos[id].stats(id)
		if stats.DLCount != nil || stats.RateCount != nil || stats.Price != nil {
			items = append(items, stats)
		}
	}
	return items, nil
}

func (i info) stats(id string) Stats {
	s := Stats{
		ProductID: id,
		// The total over language editions is 0 for a work with only one.
		DLCount:       i.DLCountTotal.int(),
		WishlistCount: i.WishlistCount.int(),
		RateAverage:   i.RateAverage2DP.value,
		RateCount:     i.RateCount.int(),
		ReviewCount:   i.ReviewCount.int(),
		Price:         i.Price.int(),
		OfficialPrice: i.OfficialPrice.int(),
	}
	if s.DLCount == nil || *s.DLCount == 0 {
		s.DLCount = i.DLCount.int()
	}
	if s.RateAverage == nil {
		s.RateAverage = i.RateAverage.value
	}
	if s.Price != nil && s.OfficialPrice != nil {
		rate := 0
		if *s.Price < *s.OfficialPrice {
			rate = int(math.Round((1 - float64(*s.Price)/float64(*s.OfficialPrice)) * 100))
		}
		s.DiscountRate = &rate
	}
	for _, r := range i.Rank {
		if r.Category != "all" {
			continue
		}
		switch r.Term {
		case "day":
			s.RankDay = r.Rank.int()
		case "week":
			s.RankWeek = r.Rank.int()
		case "month":
			s.RankMonth = r.Rank.int()
		}
	}
	return s
}
