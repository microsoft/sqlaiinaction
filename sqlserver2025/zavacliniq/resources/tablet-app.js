// Tablet App JavaScript
document.addEventListener('DOMContentLoaded', function() {
    // Update current time
    updateTime();
    setInterval(updateTime, 1000);
    
    // Initialize app
    initializeApp();
});

function updateTime() {
    const timeElement = document.getElementById('current-time');
    // Fixed time for after-hours emergency scenario
    const timeString = '2:03 AM';
    timeElement.textContent = timeString;
}

function initializeApp() {
    const generateBtn = document.getElementById('generate-btn');
    const symptomInput = document.getElementById('symptom-input');
    
    // Auto-populate the symptom input after a delay
    setTimeout(() => {
        typeText(symptomInput, 'Bad migraine, blurry vision', 50);
    }, 2000);
    
    // Add click handler for generate button
    generateBtn.addEventListener('click', generateCarePlan);
    
    // Add enter key handler for input
    symptomInput.addEventListener('keydown', function(e) {
        if (e.key === 'Enter' && !e.shiftKey) {
            e.preventDefault();
            generateCarePlan();
        }
    });
}

function typeText(element, text, speed) {
    element.focus();
    let i = 0;
    
    function typeChar() {
        if (i < text.length) {
            element.value += text.charAt(i);
            i++;
            setTimeout(typeChar, speed);
        } else {
            // Auto-generate after typing is complete
            setTimeout(() => {
                document.getElementById('generate-btn').click();
            }, 1500);
        }
    }
    
    typeChar();
}

function generateCarePlan() {
    const generateBtn = document.getElementById('generate-btn');
    const loadingContainer = document.getElementById('loading-container');
    const carePlanSection = document.getElementById('care-plan-section');
    
    // Disable button and show loading
    generateBtn.disabled = true;
    generateBtn.innerHTML = '<i class="fas fa-spinner fa-spin"></i> Generating...';
    loadingContainer.style.display = 'block';
    carePlanSection.style.display = 'none';
    
    // Simulate processing time
    setTimeout(() => {
        displayCarePlan();
        loadingContainer.style.display = 'none';
        carePlanSection.style.display = 'block';
        generateBtn.disabled = false;
        generateBtn.innerHTML = '<i class="fas fa-magic"></i> Generate Care Plan';
    }, 3000);
}

function displayCarePlan() {
    const carePlanData = {
        "care_plan": {
            "assessment": [
                {
                    "problem": "Hypertensive emergency with severe headache and visual changes",
                    "supporting_evidence": [
                        "Symptom Playbook: Headache with Neurologic Signs: Headache with BP ≥ 180/110 and confusion or visual changes: treat as hypertensive emergency per protocol; initiate IV agent and continuous BP monitoring."
                    ]
                }
            ],
            "immediate_actions": [
                "Activate emergent evaluation pathway for hypertensive emergency.",
                "Call emergency medical services if patient unable to self‑transport.",
                "Place patient in a monitored setting (ICU or ED).",
                "Start continuous cardiac telemetry and BP monitoring."
            ],
            "diagnostics": [
                "Non‑contrast head CT to rule out intracranial hemorrhage.",
                "If CT negative but suspicion remains high, obtain CTA of head and neck to evaluate for vertebral artery dissection.",
                "Obtain basic labs: CBC, CMP, serum sodium, potassium, creatinine (for renal function), coagulation profile.",
                "Consider lumbar puncture if CT/CTA negative and suspicion for meningitis or subarachnoid hemorrhage persists."
            ],
            "medications": [
                {
                    "name": "Labetalol",
                    "dose": "20 mg IV push, repeat every 10 minutes up to 60 mg total as needed to lower BP",
                    "route": "IV",
                    "frequency": "as needed",
                    "notes": "Use in hypertensive emergencies; monitor for reflex tachycardia."
                },
                {
                    "name": "Nicardipine",
                    "dose": "Start 5 mg/hr IV infusion, titrate by 2.5 mg/hr every 15 minutes to a maximum of 15 mg/hr",
                    "route": "IV",
                    "frequency": "continuous infusion",
                    "notes": "Alternative if labetalol contraindicated or inadequate BP response."
                },
                {
                    "name": "Acetaminophen",
                    "dose": "1000 mg PO",
                    "route": "PO",
                    "frequency": "q6h PRN for pain",
                    "notes": "Avoid NSAIDs due to elevated BP and renal risk."
                },
                {
                    "name": "Hydrochlorothiazide",
                    "dose": "12.5 mg PO",
                    "route": "PO",
                    "frequency": "qd",
                    "notes": "Continue baseline antihypertensive; monitor electrolytes."
                }
            ],
            "nonpharmacologic": [
                "Maintain head of bed at 30 degrees to reduce intracranial pressure.",
                "Encourage slow, controlled breathing to reduce sympathetic tone.",
                "Provide a quiet, dimly lit environment to reduce sensory overload.",
                "Encourage adequate hydration (unless contraindicated)."
            ],
            "monitoring": [
                "Blood pressure every 5 minutes until stable, then every 15–30 minutes.",
                "Heart rate and rhythm continuously.",
                "Neurological assessment (LOC, cranial nerves, motor strength, sensory) hourly.",
                "Visual acuity and field testing if feasible.",
                "Urine output hourly to assess renal perfusion.",
                "Monitor for signs of increased intracranial pressure (papilledema, nausea, vomiting)."
            ],
            "patient_education": [
                "Explain that high blood pressure can cause serious complications and requires immediate attention.",
                "Teach recognition of worsening headache, vision changes, weakness, or confusion and advise to seek emergency care promptly.",
                "Discuss importance of medication adherence and regular BP monitoring.",
                "Encourage salt restriction, weight management, and physical activity as tolerated.",
                "Inform about potential side effects of medications (e.g., dizziness from antihypertensives)."
            ],
            "follow_up": {
                "timeline": "Urgent evaluation in emergency department within 4 hours of presentation",
                "criteria_to_escalate": [
                    "Refractory hypertension despite IV therapy, worsening headache or visual symptoms, new neurological deficits, or signs of intracranial hemorrhage on imaging."
                ]
            },
            "references": [
                "Guideline: Symptom Playbook: Headache with Neurologic Signs: Severe headache with neurologic deficits...",
                "Guideline: Symptom Playbook: Headache with Neurologic Signs: Headache with BP ≥ 180/110...",
                "Guideline: Symptom Playbook: Head & Neck Pain (Adult Outpatient): Headache + neck pain with blurry or double vision..."
            ]
        }
    };
    
    const content = document.getElementById('care-plan-content');
    const timestamp = document.getElementById('plan-timestamp');
    
    // Set timestamp with current date but fixed time for after-hours scenario
    const currentDate = new Date().toLocaleDateString();
    timestamp.textContent = `Generated: ${currentDate}, 2:03 AM`;
    
    // Build care plan HTML
    let html = '';
    
    // Assessment Section
    if (carePlanData.care_plan.assessment) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-stethoscope"></i>
                    Clinical Assessment
                </div>
                <div class="plan-section-content">
        `;
        
        carePlanData.care_plan.assessment.forEach(item => {
            html += `
                <div class="assessment-item">
                    <div class="problem-title">${item.problem}</div>
                    <div class="supporting-evidence">${item.supporting_evidence[0]}</div>
                </div>
            `;
        });
        
        html += `
                </div>
            </div>
        `;
    }
    
    // Immediate Actions Section
    if (carePlanData.care_plan.immediate_actions) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-exclamation-triangle"></i>
                    Immediate Actions
                </div>
                <div class="plan-section-content">
                    <ul class="action-list">
        `;
        
        carePlanData.care_plan.immediate_actions.forEach(action => {
            html += `<li>${action}</li>`;
        });
        
        html += `
                    </ul>
                </div>
            </div>
        `;
    }
    
    // Diagnostics Section
    if (carePlanData.care_plan.diagnostics) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-microscope"></i>
                    Diagnostic Tests
                </div>
                <div class="plan-section-content">
                    <ul class="action-list">
        `;
        
        carePlanData.care_plan.diagnostics.forEach(diagnostic => {
            html += `<li>${diagnostic}</li>`;
        });
        
        html += `
                    </ul>
                </div>
            </div>
        `;
    }
    
    // Medications Section
    if (carePlanData.care_plan.medications) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-pills"></i>
                    Medications
                </div>
                <div class="plan-section-content">
        `;
        
        carePlanData.care_plan.medications.forEach(med => {
            html += `
                <div class="medication-item">
                    <div class="med-header">
                        <div class="med-name-dose">${med.name} ${med.dose}</div>
                        <div class="med-route">${med.route}</div>
                    </div>
                    <div class="med-frequency">${med.frequency}</div>
                    <div class="med-notes">${med.notes}</div>
                </div>
            `;
        });
        
        html += `
                </div>
            </div>
        `;
    }
    
    // Non-pharmacologic Section
    if (carePlanData.care_plan.nonpharmacologic) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-leaf"></i>
                    Non-Pharmacologic Care
                </div>
                <div class="plan-section-content">
                    <ul class="action-list">
        `;
        
        carePlanData.care_plan.nonpharmacologic.forEach(action => {
            html += `<li>${action}</li>`;
        });
        
        html += `
                    </ul>
                </div>
            </div>
        `;
    }
    
    // Monitoring Section
    if (carePlanData.care_plan.monitoring) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-chart-line"></i>
                    Monitoring Parameters
                </div>
                <div class="plan-section-content">
                    <ul class="action-list">
        `;
        
        carePlanData.care_plan.monitoring.forEach(monitor => {
            html += `<li>${monitor}</li>`;
        });
        
        html += `
                    </ul>
                </div>
            </div>
        `;
    }
    
    // Patient Education Section
    if (carePlanData.care_plan.patient_education) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-graduation-cap"></i>
                    Patient Education
                </div>
                <div class="plan-section-content">
                    <ul class="action-list">
        `;
        
        carePlanData.care_plan.patient_education.forEach(education => {
            html += `<li>${education}</li>`;
        });
        
        html += `
                    </ul>
                </div>
            </div>
        `;
    }
    
    // Follow-up Section
    if (carePlanData.care_plan.follow_up) {
        html += `
            <div class="plan-section">
                <div class="plan-section-header">
                    <i class="fas fa-calendar-check"></i>
                    Follow-up Plan
                </div>
                <div class="plan-section-content">
                    <div class="assessment-item">
                        <div class="problem-title">Timeline</div>
                        <p>${carePlanData.care_plan.follow_up.timeline}</p>
                    </div>
                    <div class="followup-criteria">
                        <h4>Criteria to Escalate Care</h4>
                        <ul class="criteria-list">
        `;
        
        carePlanData.care_plan.follow_up.criteria_to_escalate.forEach(criteria => {
            html += `<li>${criteria}</li>`;
        });
        
        html += `
                        </ul>
                    </div>
                </div>
            </div>
        `;
    }
    
    content.innerHTML = html;
}