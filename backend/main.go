package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/redis/go-redis/v9"
	"go.mongodb.org/mongo-driver/v2/mongo"
	"go.mongodb.org/mongo-driver/v2/mongo/options"
)

type Server struct {
	logger *slog.Logger
	rdb    *redis.Client
	mongo  *mongo.Client
}

type HealthResponse struct {
	Status    string `json:"status"`
	Redis     string `json:"redis"`
	MongoDB   string `json:"mongodb"`
	Timestamp string `json:"timestamp"`
}

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	}))
	slog.SetDefault(logger)

	redisHost := os.Getenv("REDIS_HOST")
	mongoURI := os.Getenv("MONGO_URI")

	var rdb *redis.Client
	if redisHost != "" {
		rdb = redis.NewClient(&redis.Options{
			Addr:        fmt.Sprintf("%s:6379", redisHost),
			DialTimeout: 2 * time.Second,
		})
	} else {
		logger.Warn("REDIS_HOST not set; running without active Redis connection")
	}

	var mongoClient *mongo.Client
	if mongoURI != "" {
		var err error
		mongoClient, err = mongo.Connect(options.Client().ApplyURI(mongoURI))
		if err != nil {
			logger.Error("failed to initialize MongoDB client", "error", err)
		}
	} else {
		logger.Warn("MONGO_URI not set; running without active MongoDB connection")
	}

	srv := &Server{
		logger: logger,
		rdb:    rdb,
		mongo:  mongoClient,
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", srv.handleHealth)
	mux.HandleFunc("GET /api/v1/health", srv.handleHealth)
	mux.HandleFunc("GET /api/v1/info", srv.handleInfo)

	httpServer := &http.Server{
		Addr:         ":8080",
		Handler:      srv.loggingMiddleware(mux),
		ReadTimeout:  10 * time.Second,
		WriteTimeout: 10 * time.Second,
	}

	go func() {
		logger.Info("starting backend-api server", "port", 8080)
		if err := httpServer.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			logger.Error("server listen error", "error", err)
			os.Exit(1)
		}
	}()

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit

	logger.Info("shutting down server gracefully")
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = httpServer.Shutdown(ctx)
}

func (s *Server) loggingMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		s.logger.Info("http_request",
			"method", r.Method,
			"path", r.URL.Path,
			"remote_addr", r.RemoteAddr,
			"duration_ms", time.Since(start).Milliseconds(),
		)
	})
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()

	redisStatus := "unconfigured"
	if s.rdb != nil {
		if err := s.rdb.Ping(ctx).Err(); err != nil {
			redisStatus = "unreachable"
			s.logger.Error("redis health check failed", "error", err)
		} else {
			redisStatus = "connected"
		}
	}

	mongoStatus := "unconfigured"
	if s.mongo != nil {
		if err := s.mongo.Ping(ctx, nil); err != nil {
			mongoStatus = "unreachable"
			s.logger.Error("mongodb health check failed", "error", err)
		} else {
			mongoStatus = "connected"
		}
	}

	resp := HealthResponse{
		Status:    "ok",
		Redis:     redisStatus,
		MongoDB:   mongoStatus,
		Timestamp: time.Now().UTC().Format(time.RFC3339),
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	_ = json.NewEncoder(w).Encode(resp)
}

func (s *Server) handleInfo(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]string{
		"service": "starttech-backend-api",
		"version": "1.0.0",
		"runtime": "Amazon EKS",
	})
}