package dlsite

import (
	"context"
	"io"
	"net/http"
	"reflect"
	"strings"
	"testing"
)

// pages answers requests by the end of their address, and 404 for the rest.
type pages map[string]string

func (p pages) RoundTrip(req *http.Request) (*http.Response, error) {
	for suffix, body := range p {
		if strings.HasSuffix(req.URL.String(), suffix) {
			return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(body)), Request: req}, nil
		}
	}
	return &http.Response{StatusCode: 404, Body: http.NoBody, Request: req}, nil
}

func (p pages) client() *Client { return &Client{HTTP: &http.Client{Transport: p}} }

const translationPage = `<meta property="og:image" content="//img.dlsite.jp/modpub/images2/work/doujin/RJ01479000/RJ01478826_img_main.jpg">
<h1 id="work_name"> 译名　上
 下 </h1>
<div class="c-productInfo__item"><dt class="c-productInfo__key">文件形式</dt><dd class="c-productInfo__value"><div><span>WAV</span> / MP3同梱</div></dd></div>
<div class="c-productInfo__item"><dt class="c-productInfo__key">系列名</dt><dd class="c-productInfo__value"><a href="/maniax/fsr/=/title_id/SRI0000001/order">系列</a></dd></div>`

func TestTranslationOfAWithdrawnOriginal(t *testing.T) {
	work, err := pages{"RJ01500000.html": translationPage}.client().Work(context.Background(), "RJ01500000")
	if err != nil {
		t.Fatal(err)
	}
	if work.Title != "译名　上 下" || *work.OriginalProductID != "RJ01478826" || *work.SeriesID != "SRI0000001" || *work.SeriesName != "系列" {
		t.Errorf("%+v", work)
	}
	if !reflect.DeepEqual(work.FileFormats, []string{"WAV", "MP3同梱"}) {
		t.Errorf("file formats: %q", work.FileFormats)
	}
}

func TestPageWithoutATitleIsAnError(t *testing.T) {
	if work, err := (pages{"RJ01500000.html": "<p>maintenance</p>"}).client().Work(context.Background(), "RJ01500000"); err == nil {
		t.Errorf("%+v", work)
	}
}

func TestStats(t *testing.T) {
	c := pages{
		"=A,B,C": `{"A":{"dl_count":"4714","dl_count_total":0,"rate_average":4.5,"rate_average_2dp":null,"rank":[]},"B":{"price":1100,"official_price":2200},"C":{}}`,
		"=D":     "[]",
	}.client()
	stats, err := c.BatchStats(context.Background(), []string{"A", "B", "C"})
	if err != nil {
		t.Fatal(err)
	}
	if len(stats) != 2 || *stats[0].DLCount != 4714 || *stats[0].RateAverage != 4.5 || *stats[1].DiscountRate != 50 {
		t.Errorf("%+v", stats)
	}
	if stats, err := c.BatchStats(context.Background(), []string{"D"}); err != nil || len(stats) != 0 {
		t.Errorf("%+v, %v", stats, err)
	}
}

func TestSearchAddress(t *testing.T) {
	for want, search := range map[string]Search{
		"/campaign/campaign/order/trend/per_page/30/page/2":                                 {OnSale: true, Sort: "popular"},
		"/keyword/%E8%80%B3+a%2Fb/order/review_d/per_page/30/page/2":                        {Keyword: "耳 a/b", Sort: "reviews"},
		"/keyword_creater/%22%E5%A4%A9%E7%9F%A5%E9%81%A5%22/order/trend/per_page/30/page/2": {Creator: "天知遥", Sort: "popular"},
	} {
		if got := search.address("maniax", 2); got != "https://www.dlsite.com/maniax/fsr/ajax/=/"+conditions+want {
			t.Errorf("%s", got)
		}
	}
}
