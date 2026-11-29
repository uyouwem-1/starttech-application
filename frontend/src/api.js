const API_BASE = "/api/v1";

export async function fetchHealthStatus() {
  const response = await fetch(`${API_BASE}/health`, {
    headers: { Accept: "application/json" },
    credentials: "include",
  });
  if (!response.ok) {
    throw new Error(`API health check failed: ${response.status}`);
  }
  return response.json();
}
