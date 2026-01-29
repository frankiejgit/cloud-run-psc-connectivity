import os
import socket
from fastapi import FastAPI, HTTPException
from google.cloud import storage
from google.cloud import aiplatform

app = FastAPI()

@app.get("/")
async def root():
    return {"message": "Cloud Run PSC Connectivity Test"}

@app.get("/test-gcs")
async def test_gcs():
    try:
        # Debug DNS
        hostname = "storage.googleapis.com"
        ip_address = socket.gethostbyname(hostname)
        print(f"DEBUG: Resolved {hostname} to {ip_address}")
        
        storage_client = storage.Client()
        buckets = list(storage_client.list_buckets(max_results=5))
        bucket_names = [bucket.name for bucket in buckets]
        return {"status": "success", "buckets": bucket_names, "resolved_ip": ip_address}
    except Exception as e:
        # Re-resolve in exception handler to be sure
        try:
            ip = socket.gethostbyname("storage.googleapis.com")
        except:
            ip = "unknown"
        raise HTTPException(status_code=500, detail=f"GCS Error: {str(e)} (Resolved IP: {ip})")

@app.get("/test-vertex")
async def test_vertex():
    try:
        # Vertex AI requires a project and location
        project = os.getenv("GOOGLE_CLOUD_PROJECT", "appmod-debugging")
        location = os.getenv("GOOGLE_CLOUD_LOCATION", "us-central1")
        
        aiplatform.init(project=project, location=location)
        
        # Just listing models as a connectivity test
        models = aiplatform.Model.list()
        model_names = [model.display_name for model in models]
        
        return {"status": "success", "models": model_names}
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"Vertex AI Error: {str(e)}")

if __name__ == "__main__":
    import uvicorn
    port = int(os.environ.get("PORT", 8080))
    uvicorn.run(app, host="0.0.0.0", port=port)
