package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/guiwu/server/internal/api"
	"github.com/guiwu/server/internal/config"
	"github.com/guiwu/server/internal/db"
	"github.com/guiwu/server/internal/repository"
)

func main() {
	cfg := config.Load()

	conn, err := db.Open(cfg.DBPath)
	if err != nil {
		log.Fatalf("failed to open sqlite db: %v", err)
	}
	defer conn.Close()

	if cfg.APIToken == "" {
		log.Printf("[WARN] GUIWU_API_TOKEN is empty; API is open without authentication (fine for local dev, set a token in production)")
	}

	store := repository.New(conn)
	handler := api.NewHandler(store, cfg.DataDir, cfg.UploadDir)
	router := api.NewRouter(handler, cfg.APIToken, cfg.UploadDir)

	srv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           router,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		log.Printf("guiwud listening on %s (db=%s, uploads=%s)", cfg.Addr, cfg.DBPath, cfg.UploadDir)
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("server error: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)
	<-stop

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
	log.Println("guiwud stopped gracefully")
}
