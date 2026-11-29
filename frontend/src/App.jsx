import { useEffect, useState } from "react";
import { fetchHealthStatus } from "./api";

export default function App() {
  const [health, setHealth] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    fetchHealthStatus()
      .then(setHealth)
      .catch((err) => setError(err.message));
  }, []);

  return (
    <main
      style={{
        fontFamily: "system-ui, sans-serif",
        maxWidth: "720px",
        margin: "3rem auto",
        padding: "0 1rem",
      }}
    >
      <h1>StartTech Cloud Platform</h1>
      <p>Unified CloudFront HTTPS Routing (S3 SPA + Amazon EKS Go API)</p>
      {error && <p style={{ color: "crimson" }}>Error: {error}</p>}
      {health ? (
        <pre
          style={{
            background: "#f4f4f5",
            padding: "1rem",
            borderRadius: "6px",
          }}
        >
          {JSON.stringify(health, null, 2)}
        </pre>
      ) : (
        !error && <p>Checking backend connectivity...</p>
      )}
    </main>
  );
}
