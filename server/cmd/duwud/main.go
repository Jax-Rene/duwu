package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/duwu/server/internal/api"
	"github.com/duwu/server/internal/config"
	"github.com/duwu/server/internal/db"
	"github.com/duwu/server/internal/repository"
)

func main() {
	cfg := config.Load()
	if err := cfg.Validate(); err != nil {
		log.Fatalf("invalid server configuration: %v", err)
	}

	conn, err := db.Open(cfg.DBPath)
	if err != nil {
		log.Fatalf("failed to open sqlite db: %v", err)
	}
	defer conn.Close()

	if cfg.PublicUploads {
		log.Printf("[WARN] DUWU_PUBLIC_UPLOADS=true; uploaded images under /uploads/ are readable without authentication")
	}

	store := repository.New(conn)
	handler := api.NewHandler(store, cfg.DataDir, cfg.UploadDir)
	router := api.NewRouterWithOptions(handler, cfg.APIToken, cfg.UploadDir, api.RouterOptions{
		PublicUploads: cfg.PublicUploads,
	})

	srv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           router,
		ReadHeaderTimeout: 10 * time.Second,
	}

	monitorCtx, cancelMonitor := context.WithCancel(context.Background())
	if cfg.PriceCheckTick > 0 {
		go func() {
			log.Printf("[price-monitor] enabled tick=%s", cfg.PriceCheckTick)
			ticker := time.NewTicker(cfg.PriceCheckTick)
			defer ticker.Stop()
			for {
				select {
				case <-monitorCtx.Done():
					return
				case <-ticker.C:
					handler.RunScheduledWishPriceChecks(monitorCtx)
				}
			}
		}()
	}

	go func() {
		log.Printf("duwud listening on %s (db=%s, uploads=%s)", cfg.Addr, cfg.DBPath, cfg.UploadDir)
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("server error: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)
	<-stop

	cancelMonitor()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
	log.Println("duwud stopped gracefully")
}
