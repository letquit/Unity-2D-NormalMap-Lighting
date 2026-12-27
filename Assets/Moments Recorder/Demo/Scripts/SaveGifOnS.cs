using UnityEngine;
using UnityEngine.InputSystem;

namespace Moments.Demo
{
    [RequireComponent(typeof(Recorder))]
    public sealed class SaveGifOnS : MonoBehaviour
    {
        private Recorder recorder;
        private volatile bool fileSaved;
        private string savedFilePath;

        private void Awake()
        {
            recorder = GetComponent<Recorder>();
        }

        private void Start()
        {
            recorder.OnPreProcessingDone = ResumeRecording;
            recorder.OnFileSaved = HandleFileSaved;

            // Recorder starts paused by default, so begin buffering frames automatically.
            recorder.Record();
        }

        private void ResumeRecording()
        {
            // Save() clears the frame queue and pauses the recorder after preprocessing.
            recorder.Record();
        }

        private void HandleFileSaved(int workerId, string filepath)
        {
            savedFilePath = filepath;
            fileSaved = true;
        }

        private void Update()
        {
            if (fileSaved)
            {
                fileSaved = false;
                Debug.Log("GIF saved to: " + savedFilePath);
            }

            Keyboard keyboard = Keyboard.current;
            if (keyboard == null || !keyboard.sKey.wasPressedThisFrame)
                return;

            if (recorder.State == RecorderState.PreProcessing)
            {
                Debug.Log("Moments Recorder is still saving the previous GIF.");
                return;
            }

            recorder.Save();
            Debug.Log("GIF export started.");
        }
    }
}
