package backend

import (
	"bytes"
	"encoding/json"
	"fmt"
	"log"
	"os/exec"
	"strings"
)

type Calibre struct {
	backend *Backend
}

func NewCalibre(backend *Backend) *Calibre {
	return &Calibre{
		backend: backend,
	}
}

func calibreExists() bool {
	_, err := exec.LookPath("calibredb")
	return err != nil
}

type CalibreBook struct {
	Author  string   `json:"authors"`
	Cover   string   `json:"cover"`
	Formats []string `json:"formats"`
	Id      int64    `json:"id"`
	Title   string   `json:"title"`
	Exists  bool     `json:"exists"`
}

func extractJSON(input string) string {
	// Find the starting position of a JSON array
	startIdx := strings.Index(input, "[")
	if startIdx == -1 {
		return "" // No opening bracket found
	}

	// Track nested brackets
	depth := 1
	for i := startIdx + 1; i < len(input); i++ {
		switch input[i] {
		case '[':
			depth++
		case ']':
			depth--
			if depth == 0 {
				// We found the matching closing bracket
				return input[startIdx : i+1]
			}
		case '"':
			// Skip string content to avoid counting brackets inside strings
			i++
			for i < len(input) && input[i] != '"' {
				// Handle escaped quotes
				if input[i] == '\\' && i+1 < len(input) {
					i++
				}
				i++
			}
		}
	}

	return "" // No matching closing bracket found
}

func (c *Calibre) GetCalibreBooks() ([]CalibreBook, error) {
	books := []CalibreBook{}
	// TODO have user specify calibre dictionary (optional)
	calibre := exec.Command("calibredb", "list",
		"--for-machine",
		"--fields", "cover,authors,title,formats")

	var stdout, stderr bytes.Buffer
	calibre.Stdout = &stdout
	calibre.Stderr = &stderr
	err := calibre.Run()
	if err != nil {
		return books, fmt.Errorf("%v, %v", err, stderr.String())
	}

	// Get the command output
	output := stdout.String()

	match := extractJSON(output)

	if match == "" {
		return books, fmt.Errorf("%v", "No valid JSON found in the output\n")
	}

	// Parse the JSON to verify it's valid
	err = json.Unmarshal([]byte(match), &books)
	if err != nil {
		log.Println("get books Error")
		log.Println(err)
		return books, err
	}

	for i := range books {
		exists, err := c.backend.BookLibrary.BookExists(
			books[i].Author, books[i].Title)
		if err != nil {
			return nil, err
		}
		books[i].Exists = exists
	}

	return books, nil
}

func (c *Calibre) ImportCalibreBooks(books []CalibreBook) error {
	c.backend.setupProgress("Processing calibre books", len(books))
	for _, book := range books {
		log.Println("Trying", book.Author, book.Title)
		exists, err := c.backend.BookLibrary.BookExists(book.Author, book.Title)
		if err != nil {
			log.Println("error ", err)
			return err
		}
		if !exists {
			log.Println("Potential new book", book.Author, book.Title)
			foundTxt := false
			for _, format := range book.Formats {
				if strings.HasSuffix(format, ".txt") {
					_, err := c.backend.BookLibrary.AddBook(book.Author, book.Title, book.Cover, format)
					if err != nil {
						log.Println("error ", err)
						return err
					}
					foundTxt = true
					break
				}
			}
			if !foundTxt {
				return fmt.Errorf(
					"Failed to find txt format for %s-%s, please use calibre to convert to txt",
					book.Author, book.Title)
			}

		} else {
			log.Println("It exists")
		}
		c.backend.KnownWords.SyncFrequency()
		c.backend.progress()
	}
	return nil
}
