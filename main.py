import os 
from fastapi import FastAPI
app=FastAPI()


@app.get("/")
def root():

    return {"replica":os.environ.get("REPLICA_ID","unknown"),"status":"ok"}
@app.get("/health")

def get_health():
    return{"status":"healthy"}



