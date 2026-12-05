package fanza

import (
	"fmt"
	"strings"
)

// Field names come from the queries in FANZA's own front-end bundle (video.dmm.co.jp); introspection is disabled.

const searchQuery = `query Search($queryWord: String!, $limit: Int!) {
  legacySearchPPV(limit: $limit, offset: 0, floor: AV, sort: SALES_RANK_SCORE, queryWord: $queryWord, facetLimit: 1, includeExplicit: true, excludeUndelivered: false) {
    result { contents { id } }
  }
}`

const candidateFragment = `fragment Candidate on PPVContent {
  id
  makerContentId
  title
  deliveryStartDate
  packageImage { mediumUrl }
  actresses { name }
}`

const workQuery = `query Work($id: ID!) {
  ppvContent(id: $id) {
    id
    makerContentId
    title
    description
    isExclusiveDelivery
    releaseStatus
    contentType
    deliveryStartDate
    makerReleasedAt
    duration
    actresses { id name nameRuby imageUrl }
    directors { id name }
    series { id name }
    maker { id name }
    label { id name }
    genres { id name }
    relatedTags(limit: 16) {
      ... on ContentTagGroup { tags { id name } }
      ... on ContentTag { id name }
    }
    packageImage { largeUrl mediumUrl }
    sampleImages { imageUrl largeImageUrl }
    sample2DMovie { highestMovieUrl }
    sampleVRMovie { highestMovieUrl }
    weeklyRanking: ranking(term: Weekly)
    monthlyRanking: ranking(term: Monthly)
    wishlistCount
  }
  reviewSummary(contentId: $id) {
    average
    total
    withCommentTotal
    distributions { rating total }
  }
}`

const reviewsQuery = `query Reviews($id: ID!, $sort: ReviewSort!, $offset: Int!, $limit: Int!) {
  reviews(contentId: $id, sort: $sort, limit: $limit, offset: $offset) {
    items { id title rating nickname isPurchased comment helpfulCount publishDate }
  }
}`

const sampleQuery = `query Sample($id: ID!) {
  ppvContent(id: $id) {
    sample2DMovie { highestMovieUrl }
    sampleVRMovie { highestMovieUrl }
  }
}`

// candidatesQuery fetches several works in one request, aliased c0, c1, ...
func candidatesQuery(ids []string) (string, map[string]any) {
	var params, fields strings.Builder
	variables := make(map[string]any, len(ids))
	for i, id := range ids {
		name := fmt.Sprintf("c%d", i)
		variables[name] = id
		fmt.Fprintf(&params, "$%s: ID! ", name)
		fmt.Fprintf(&fields, "  %s: ppvContent(id: $%s) { ...Candidate }\n", name, name)
	}
	return fmt.Sprintf("query Candidates(%s) {\n%s}\n%s", params.String(), fields.String(), candidateFragment), variables
}

const rankingQuery = `query Ranking($limit: Int!, $offset: Int!, $filter: PPVContentRankingFilterInput) {
  ppvContentRanking(limit: $limit, offset: $offset, filter: $filter) { items { id rank } }
}`

const listQuery = `query List($limit: Int!, $offset: Int!, $sort: ContentSearchPPVSort!, $queryWord: String, $filter: ContentSearchPPVFilterInput, $excludeUndelivered: Boolean!) {
  legacySearchPPV(limit: $limit, offset: $offset, floor: AV, sort: $sort, queryWord: $queryWord, filter: $filter, facetLimit: 1, includeExplicit: true, excludeUndelivered: $excludeUndelivered) {
    result {
      contents { id }
      pageInfo { hasNext totalCount }
    }
  }
}`

const listFragment = `fragment ListContent on PPVContent {
  id
  makerContentId
  title
  contentType
  releaseStatus
  isExclusiveDelivery
  deliveryStartDate
  packageImage { mediumUrl }
  actresses { name }
  pricing { lowestEffectivePriceInclusiveTax lowestRegularPriceInclusiveTax sale { endAt } }
}`

// listItemsQuery fetches the works of a list page and their rating in one
// request, aliased c0, r0, c1, r1, ...
func listItemsQuery(ids []string) (string, map[string]any) {
	var params, fields strings.Builder
	variables := make(map[string]any, len(ids))
	for i, id := range ids {
		name := fmt.Sprintf("c%d", i)
		variables[name] = id
		fmt.Fprintf(&params, "$%s: ID! ", name)
		fmt.Fprintf(&fields, "  %s: ppvContent(id: $%s) { ...ListContent }\n", name, name)
		fmt.Fprintf(&fields, "  r%d: reviewSummary(contentId: $%s) { average total }\n", i, name)
	}
	return fmt.Sprintf("query ListItems(%s) {\n%s}\n%s", params.String(), fields.String(), listFragment), variables
}

// statsQuery fetches the fast-changing numbers of several works in one
// request, aliased c0, r0, c1, r1, ...
func statsQuery(ids []string) (string, map[string]any) {
	var params, fields strings.Builder
	variables := make(map[string]any, len(ids))
	for i, id := range ids {
		name := fmt.Sprintf("c%d", i)
		variables[name] = id
		fmt.Fprintf(&params, "$%s: ID! ", name)
		fmt.Fprintf(&fields, "  %s: ppvContent(id: $%s) { id weeklyRanking: ranking(term: Weekly) monthlyRanking: ranking(term: Monthly) wishlistCount }\n", name, name)
		fmt.Fprintf(&fields, "  r%d: reviewSummary(contentId: $%s) { average total withCommentTotal distributions { rating total } }\n", i, name)
	}
	return fmt.Sprintf("query Stats(%s) {\n%s}", params.String(), fields.String()), variables
}
