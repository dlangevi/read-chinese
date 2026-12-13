package backend

import (
	"errors"
	"fmt"
	"strings"

	"github.com/go-resty/resty/v2"
)

const (
	IMAGEURI   = "https://api.bing.microsoft.com"
	PIXABAYURI = "https://pixabay.com/api/"
)

// The format Pixabay responds in
type PixabayHit struct {
	PageURL         string `json:"pageURL"`
	WebformatURL    string `json:"webformatURL"`
	WebformatWidth  int64  `json:"webformatWidth"`
	WebformatHeight int64  `json:"webformatHeight"`
	User            string `json:"user"`
	Tags            string `json:"tags"`
}

type PixabayResponse struct {
	Total     int64        `json:"total"`
	TotalHits int64        `json:"totalHits"`
	Hits      []PixabayHit `json:"hits"`
}

type ThumbnailInfo struct {
	Width  int64 `json:"width"`
	Height int64 `json:"height"`
}

// The format Azure responds in
type AzureImageInfo struct {
	Name          string
	ThumbnailUrl  string
	Width         int64
	Height        int64
	ContentUrl    string
	ThumbnailInfo ThumbnailInfo `json:"thumbnail"`
}

type CoverImage struct {
	Url         string `json:"url,omitempty"`
	ImageWidth  int64  `json:"imageWidth,omitEmpty"`
	ImageHeight int64  `json:"imageHeight,omitEmpty"`
}

type ImageInfo struct {
	Name        string `json:"name,omitempty"`
	Url         string `json:"url,omitempty"`
	ImageData   string `json:"imageData,omitempty"`
	ImageWidth  int64  `json:"imageWidth,omitEmpty"`
	ImageHeight int64  `json:"imageHeight,omitEmpty"`
}

type ImageResponse struct {
	Value []AzureImageInfo
}

type ImageClient struct {
	httpClient   *resty.Client
	userSettings *UserSettings
	dictionaries *Dictionaries
}

func NewImageClient(
	userSettings *UserSettings,
	dictionaries *Dictionaries,
) *ImageClient {
	client := &ImageClient{
		httpClient:   resty.New(),
		userSettings: userSettings,
		dictionaries: dictionaries,
	}
	return client
}

// pixabaySearch performs a single Pixabay search. lang should be "zh" for a
// Chinese-text query, or "" to let Pixabay default to matching English tags.
func (i *ImageClient) pixabaySearch(query string, lang string) ([]ImageInfo, error) {
	params := map[string]string{
		"key":        i.userSettings.AzureConfig.PixabayApiKey,
		"q":          query,
		"image_type": "photo",
		"safesearch": "true",
		"per_page":   "30",
	}
	if lang != "" {
		params["lang"] = lang
	}

	result := &PixabayResponse{}
	resp, err := i.httpClient.R().
		SetQueryParams(params).
		SetResult(result).
		Get(PIXABAYURI)
	if err != nil {
		return nil, err
	}
	if resp.IsError() {
		return nil, errors.New(fmt.Sprintf("pixabay image search failed: %s", resp.String()))
	}

	imageInfo := []ImageInfo{}
	for _, hit := range result.Hits {
		imageInfo = append(imageInfo, ImageInfo{
			Name:        hit.Tags,
			Url:         hit.WebformatURL,
			ImageWidth:  hit.WebformatWidth,
			ImageHeight: hit.WebformatHeight,
		})
	}

	return imageInfo, nil
}

// cedictGlosses returns a word's CEDICT definitions, flattened in order
// (first reading before second, and within a reading, the plainer/more
// literal glosses CEDICT lists first before idiomatic ones later).
func (i *ImageClient) cedictGlosses(word string) []string {
	if i.dictionaries == nil || i.dictionaries.PrimaryDict == nil {
		return nil
	}
	glosses := []string{}
	for _, entry := range i.dictionaries.PrimaryDict.GetDefinitions(word) {
		for _, gloss := range strings.Split(entry, "/") {
			gloss = strings.TrimSpace(gloss)
			if gloss != "" {
				glosses = append(glosses, gloss)
			}
		}
	}
	return glosses
}

func dedupeImages(images []ImageInfo) []ImageInfo {
	seen := map[string]bool{}
	deduped := []ImageInfo{}
	for _, image := range images {
		if seen[image.Url] {
			continue
		}
		seen[image.Url] = true
		deduped = append(deduped, image)
	}
	return deduped
}

// SearchImages looks for flashcard images for a Chinese word. Pixabay's
// search is closer to plain keyword/tag matching than real translation, so
// searching the bare Chinese word works for concrete nouns but turns up
// nothing useful for anything more abstract (verbs, idioms, grammar words).
// To cover that, we search both the Chinese word and its first (plainest)
// CEDICT gloss and mix the results together; if that comes up empty, we
// fall back to trying up to 3 more glosses in order, one at a time, since
// later glosses tend to be more idiomatic and thus less useful.
func (i *ImageClient) SearchImages(query string) ([]ImageInfo, error) {
	glosses := i.cedictGlosses(query)

	chineseResults, chineseErr := i.pixabaySearch(query, "zh")
	var glossResults []ImageInfo
	var glossErr error
	if len(glosses) > 0 {
		glossResults, glossErr = i.pixabaySearch(glosses[0], "")
	}
	if chineseErr != nil && glossErr != nil {
		return nil, chineseErr
	}

	combined := dedupeImages(append(append([]ImageInfo{}, chineseResults...), glossResults...))
	if len(combined) > 0 {
		return combined, nil
	}

	if len(glosses) > 1 {
		for _, gloss := range glosses[1:min(4, len(glosses))] {
			results, err := i.pixabaySearch(gloss, "")
			if err != nil {
				continue
			}
			if len(results) > 0 {
				return results, nil
			}
		}
	}

	return combined, nil
}

func (i *ImageClient) SearchBookCovers(author string, title string) ([]CoverImage, error) {
	i.httpClient.SetBaseURL(IMAGEURI)
	result := &ImageResponse{}
	query := fmt.Sprintf("%s-%s", author, title)
	_, err := i.httpClient.R().
		SetHeader("Ocp-Apim-Subscription-Key",
			i.userSettings.AzureConfig.AzureImageApiKey).
		SetQueryParams(map[string]string{
			"q":          query,
			"count":      "15",
			"safeSearch": "Strict",
			"imageType":  "Photo",
			"setLang":    "zh-hans",
			"cc":         "zh-CN",
		}).
		SetResult(result).
		Get("/v7.0/images/search")
		// TODO need some better way of error detection
	if len(result.Value) != 15 {
		err = errors.New(fmt.Sprintf("Something failed with imageSearch %v", len(result.Value)))
	}

	imageInfo := []CoverImage{}
	for _, image := range result.Value {
		imageInfo = append(imageInfo, CoverImage{
			Url:         image.ContentUrl,
			ImageWidth:  image.Width,
			ImageHeight: image.Height,
		})
	}

	return imageInfo, err

}
